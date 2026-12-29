// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// Arrays that hold a secret and grow (#363): the storage they leave is wiped, or they never leave it.
@Suite("Secret arrays")
struct SecretArraysTests {
    /// Where the array's elements lie: the same address before and after means that no append moved it.
    static func address(_ array: [UInt8]) -> UInt? {
        array.withUnsafeBytes { $0.baseAddress.map { UInt(bitPattern: $0) } }
    }

    @Test("Moving a secret leaves zeros in the storage it left, and the same bytes in the new one")
    func moveWipes() {
        var old = [UInt8](1...32)
        let before = Self.address(old)
        let moved = old.movedSecret(capacity: 100)
        #expect(moved == [UInt8](1...32))
        #expect(moved.capacity >= 100)
        // Wiped in place: the same storage, now zeros, not a zeroed copy of it.
        #expect(Self.address(old) == before)
        #expect(old == [UInt8](repeating: 0, count: 32))
    }

    @Test("Appending past the capacity, one by one or together, gives the same bytes as a plain array")
    func appendGrows() {
        var secret: [UInt8] = [], plain: [UInt8] = []
        for round in 0..<200 {
            let piece = [UInt8](repeating: UInt8(truncatingIfNeeded: round), count: round % 7)
            secret.appendSecret(contentsOf: piece)
            secret.appendSecret(0xFF)
            plain += piece + [0xFF]
        }
        #expect(secret == plain)
    }

    @Test("Growth asks for at least twice the capacity, so appending stays linear, and never for more than the limit")
    func growth() {
        var doubling = [UInt8](repeating: 1, count: 1_000)
        let capacity = doubling.capacity
        doubling.appendSecret(contentsOf: [UInt8](repeating: 2, count: capacity - 1_000 + 1))
        #expect(doubling.capacity >= 2 * capacity)
        // The allocator may round up, by far less than the doubling to 200 000 that the limit forbids.
        var limited = [UInt8](repeating: 1, count: 100_000)
        limited.appendSecret(contentsOf: [UInt8](repeating: 2, count: 20_000), limit: 120_000)
        #expect(limited.count == 120_000)
        #expect(limited.capacity < 150_000)
    }

    @Test("A reserved secret does not move while it is filled")
    func reservedDoesNotMove() {
        var addresses: Set<UInt?> = []
        let secret = [UInt8](secretCount: 1_096) { secret in
            for byte in 0..<1_096 {
                secret.append(UInt8(truncatingIfNeeded: byte))
                addresses.insert(Self.address(secret))
            }
        }
        #expect(addresses == [Self.address(secret)])
    }

    @Test("After a reserve, plain appends up to that size do not move the secret, even past the first capacity")
    func reserveThenAppend() {
        var secret = [UInt8](repeating: 1, count: 100)
        let added = secret.capacity * 3
        secret.reserveSecret(adding: added)
        let before = Self.address(secret)
        for _ in 0..<added { secret.append(2) }
        #expect(Self.address(secret) == before)
        #expect(secret == [UInt8](repeating: 1, count: 100) + [UInt8](repeating: 2, count: added))
    }

    #if DEBUG && (os(macOS) || os(Linux))
    // The check is an `assert`: absent from a release build (the benchmarks run in release). Exit tests do not exist on
    // iOS, for which `compile-check.yml` builds these tests.
    @Test("A size that does not match what is written stops a debug build, so every test that derives a key checks its sizes")
    func wrongSizeIsCaught() async {
        await #expect(processExitsWith: .failure) {
            _ = [UInt8](secretCount: 64) { $0 += [UInt8](repeating: 1, count: 65) }
        }
        await #expect(processExitsWith: .success) {
            _ = [UInt8](secretCount: 64) { $0 += [UInt8](repeating: 1, count: 64) }
        }
    }

    @Test("An append without room, and a wipe of a shared storage, stop a debug build")
    func misuseIsCaught() async {
        await #expect(processExitsWith: .failure) {
            var secret = [UInt8](repeating: 1, count: 8)
            for _ in 0...secret.capacity { secret.appendReserved(2) }
        }
        await #expect(processExitsWith: .failure) {
            var secret = [UInt8](repeating: 1, count: 8)
            let other = secret
            PlatformCrypto.zeroizeUnshared(&secret)
            withExtendedLifetime(other) {}
        }
    }
    #endif

    @Test("A key file's digits spread over white space, and a Base32 seed typed in groups, still decode")
    func reservedForText() {
        let spaced = "JBSW Y3DP\tEHPK 3PXP"
        #expect(Base32.decode(spaced) == Base32.decode("JBSWY3DPEHPK3PXP"))
        #expect(Base32.decode(spaced)?.count == 10)
    }
}
