// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #313: the waits of the save tests are woken by what they wait for, and fail when it never comes.
@MainActor
@Suite("Waits of the tests", .timeLimit(.minutes(1)))
struct TestEventTests {
    @Test("Signalled before the wait: not lost; one wait for each count, all woken, each at its own")
    func order() async {
        let event = TestEvent()
        event.signal()
        #expect(await event.wait())
        let log = EventLog()
        let waits = [2, 2, 3].map { count in
            Task {
                let came = await event.wait(for: count)
                log.add("\(count)")
                return came
            }
        }
        // From another thread, as a save does.
        await Task.detached { event.signal() }.value
        #expect(await waits[0].value)
        #expect(await waits[1].value)
        #expect(log.events == ["2", "2"])
        event.signal()
        #expect(await waits[2].value)
    }

    @Test("Signals and waits that cross, many times: none is lost")
    func crossing() async {
        for _ in 0..<2_000 {
            let event = TestEvent()
            let signal = Task.detached { event.signal() }
            #expect(await event.wait())
            await signal.value
        }
    }

    @Test("Nothing comes and the test is cancelled, as by its time limit: the waits end and say what never came")
    func cancelled() async {
        let held = SaveStateTests.HeldSave()
        let model = UnlockModel()
        await withKnownIssue {
            let wait = Task { await held.started() }
            // Cancelled once it waits; the one below, before it does.
            await Task { @MainActor in }.value
            wait.cancel()
            await wait.value
        } matching: { "\($0)".contains("save number 1 never started") }
        await withKnownIssue {
            let wait = Task { await StorageTests.until("the save starts") { model.isSaving } }
            wait.cancel()
            await wait.value
        } matching: { "\($0)".contains("never came: the save starts") }
    }

    @Test("A wait on observed state goes on after the change")
    func observed() async {
        let model = UnlockModel()
        let wait = Task {
            await StorageTests.until("the save starts") { model.isSaving }
            return model.isSaving
        }
        // The wait is under way when the state changes.
        await Task { @MainActor in }.value
        model.isSaving = true
        #expect(await wait.value)
    }
}
