// SPDX-License-Identifier: MPL-2.0
import Foundation

/// XML text helpers shared by every XML reader of the package (key files, inner stream, database).
enum XMLText {
    /// XML 1.0 §2.3 `S`: space, tab, carriage return, line feed; also the four characters .NET
    /// `Convert.FromBase64String` ignores (KDBX-NOTES G10).
    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A
    }

    /// Base64 (RFC 4648 §4) with XML white space allowed anywhere (tolerant reader, KDBX-NOTES G10); nil if it is not
    /// Base64: a character outside the alphabet, a length (white space removed) that is not a multiple of 4, or '='
    /// anywhere but in the last one or two places. Decoded in one pass into one buffer: the parser calls it for every
    /// UUID, time and protected value.
    static func decodeBase64(_ text: some StringProtocol) -> [UInt8]? {
        var output: [UInt8] = []
        output.reserveCapacity(text.utf8.count / 4 * 3)
        var group: UInt32 = 0, count = 0, padding = 0
        for byte in text.utf8 where !isWhitespace(byte) {
            let value: UInt8
            if byte == UInt8(ascii: "=") {
                padding += 1
                value = 0
            } else {
                guard padding == 0, let decoded = base64Value(byte) else { return nil }
                value = decoded
            }
            group = group << 6 | UInt32(value)
            count += 1
            if count == 4 {
                guard padding <= 2 else { return nil }
                output.append(UInt8(truncatingIfNeeded: group >> 16))
                if padding < 2 { output.append(UInt8(truncatingIfNeeded: group >> 8)) }
                if padding < 1 { output.append(UInt8(truncatingIfNeeded: group)) }
                // After a padded group nothing may follow: the next character fails `padding == 0` above.
                group = 0
                count = 0
            }
        }
        return count == 0 ? output : nil
    }

    /// The RFC 4648 Table 1 value of a Base64 character.
    private static func base64Value(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte - UInt8(ascii: "A")
        case UInt8(ascii: "a")...UInt8(ascii: "z"): byte - UInt8(ascii: "a") + 26
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0") + 52
        case UInt8(ascii: "+"): 62
        case UInt8(ascii: "/"): 63
        default: nil
        }
    }

    /// The text without leading and trailing XML white space.
    static func trimmed(_ text: String) -> Substring {
        let utf8 = text.utf8
        guard let first = utf8.firstIndex(where: { !isWhitespace($0) }),
              let last = utf8.lastIndex(where: { !isWhitespace($0) }) else { return "" }
        return text[first...last]
    }

    /// True when the text is only XML white space (formatting between elements).
    static func isBlank(_ text: String) -> Bool {
        text.utf8.allSatisfy(isWhitespace)
    }

    /// The offset of the first byte that is not well-formed UTF-8 (RFC 3629 §4: no overlong form, no surrogate,
    /// nothing above U+10FFFF) or is NUL (never legal in XML 1.0 §2.2: how UTF-16 and UCS-4 look), or nil. ASCII runs
    /// are skipped 8 bytes at a time.
    static func firstInvalidUTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        var index = 0
        let count = bytes.count
        while index < count {
            if index + 8 <= count,
               Self.isASCIIWithoutNUL(UnsafeRawPointer(bytes.baseAddress.unsafelyUnwrapped + index).loadUnaligned(as: UInt64.self)) {
                index += 8
                continue
            }
            let lead = bytes[index]
            if lead == 0 { return index }
            guard lead >= 0x80 else {
                index += 1
                continue
            }
            guard let length = sequenceLength(bytes, at: index) else { return index }
            index += length
        }
        return nil
    }

    /// Eight bytes, none above 0x7F and none 0x00 (the classic "has zero byte" test on the word).
    private static func isASCIIWithoutNUL(_ word: UInt64) -> Bool {
        let high: UInt64 = 0x8080_8080_8080_8080, ones: UInt64 = 0x0101_0101_0101_0101
        return word & high == 0 && (word &- ones) & ~word & high == 0
    }

    /// The length of the well-formed multi-byte sequence at `index` (RFC 3629 §4 table), or nil.
    private static func sequenceLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int? {
        let lead = bytes[index]
        let length: Int, second: ClosedRange<UInt8>
        switch lead {
        case 0xC2...0xDF: (length, second) = (2, 0x80...0xBF)
        case 0xE0: (length, second) = (3, 0xA0...0xBF)
        case 0xE1...0xEC, 0xEE...0xEF: (length, second) = (3, 0x80...0xBF)
        case 0xED: (length, second) = (3, 0x80...0x9F)
        case 0xF0: (length, second) = (4, 0x90...0xBF)
        case 0xF1...0xF3: (length, second) = (4, 0x80...0xBF)
        case 0xF4: (length, second) = (4, 0x80...0x8F)
        default: return nil
        }
        guard index + length <= bytes.count, second.contains(bytes[index + 1]) else { return nil }
        for offset in 2..<length where !(0x80...0xBF).contains(bytes[index + offset]) { return nil }
        return length
    }
}

/// Decoders for the simple types of the XML schema (https://keepass.info/help/download/KDBX_XML.xsd). Leading and
/// trailing white space is ignored (XSD white-space facet "collapse" of the numeric, Base64 and enumerated types); an
/// empty value is `nil`: the element counts as absent.
enum XMLValue {
    /// The text is not a value of the element's type.
    struct Invalid: Error {}

    /// XSD `TBool`: "True" or "False"; the case is ignored, as KeePass-compatible writers differ (LOT-010 brief).
    static func bool(_ text: String) throws(Invalid) -> Bool? { // swiftlint:disable:this discouraged_optional_boolean
        let value = trimmed(text)
        if value.isEmpty { return nil }
        if value.caseInsensitiveCompare("true") == .orderedSame { return true }
        if value.caseInsensitiveCompare("false") == .orderedSame { return false }
        throw Invalid()
    }

    /// XSD `TNullableBoolEx`: "null", "true" or "false", any case.
    static func inheritable(_ text: String) throws(Invalid) -> InheritableSetting? {
        let value = trimmed(text)
        if value.isEmpty { return nil }
        if value.caseInsensitiveCompare("null") == .orderedSame { return .inherit }
        return try bool(String(value)).map { $0 ? .enabled : .disabled }
    }

    /// A decimal integer of type `T` (XSD `xs:int`, `xs:long`, `xs:unsignedInt`, `xs:unsignedLong`), optionally with
    /// a lower bound (`TNonNegativeInt`, the -1 minimum of the history and master key settings).
    static func integer<T: FixedWidthInteger>(_ text: String, minimum: T = .min) throws(Invalid) -> T? {
        let value = trimmed(text)
        if value.isEmpty { return nil }
        guard let number = T(value, radix: 10), number >= minimum else { throw Invalid() }
        return number
    }

    /// XSD `TUuid`: Base64 of 16 bytes.
    static func uuid(_ text: String) throws(Invalid) -> UUID? {
        guard let bytes = try base64(text) else { return nil }
        guard bytes.count == 16 else { throw Invalid() }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// `xs:base64Binary`, white space anywhere ignored (KDBX-NOTES G10).
    static func base64(_ text: String) throws(Invalid) -> [UInt8]? {
        if isBlank(text) { return nil }
        guard let bytes = XMLText.decodeBase64(text) else { throw Invalid() }
        return bytes
    }

    /// XSD `TDateTime`. KDBX 4: Base64 of a little-endian Int64 count of seconds since 0001-01-01 00:00:00 UTC (the
    /// XSD annotation, kdbx_4.html). KDBX 3.1 and plain XML: `xs:dateTime` text; also accepted in KDBX 4 (KDBX-NOTES G9).
    /// The binary form is exactly 12 Base64 characters for 8 bytes; ISO text always has '-' and ':', which Base64 lacks.
    static func timestamp(_ text: String) throws(Invalid) -> KDBXTimestamp? {
        let value = trimmed(text)
        if value.isEmpty { return nil }
        if value.utf8.count == 12, let bytes = XMLText.decodeBase64(value), bytes.count == 8 {
            let seconds = bytes.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            return KDBXTimestamp(secondsSinceYearOne: Int64(bitPattern: seconds))
        }
        return try ISO8601Text.parse(Array(value.utf8))
    }

    private static func trimmed(_ text: String) -> Substring {
        XMLText.trimmed(text)
    }

    private static func isBlank(_ text: String) -> Bool {
        XMLText.isBlank(text)
    }
}

/// `xs:dateTime` as KeePass writes it in KDBX 3.1 ("2026-12-02T09:15:40Z", derived/KEEFORGE-132966f.md G1.7), read
/// without a locale-dependent formatter: `YYYY-MM-DDThh:mm:ss`, an optional fraction (dropped: KDBX 4 stores whole
/// seconds), then `Z`, an offset `±hh:mm`, or nothing (read as UTC; KDBX-NOTES G9). Years 0001 to 9999.
enum ISO8601Text {
    /// Days from 0001-01-01 to 1970-01-01 (62 135 596 800 s / 86 400, xml-model.json).
    private static let daysFromYearOneToUnixEpoch: Int64 = 719_162

    static func parse(_ bytes: [UInt8]) throws(XMLValue.Invalid) -> KDBXTimestamp {
        var cursor = Cursor(bytes: bytes)
        let year = try cursor.number(digits: 4), month = try cursor.number(digits: 2, after: "-")
        let day = try cursor.number(digits: 2, after: "-"), hour = try cursor.number(digits: 2, after: "T")
        let minute = try cursor.number(digits: 2, after: ":"), second = try cursor.number(digits: 2, after: ":")
        if cursor.skip(".") {
            guard cursor.skipDigits() > 0 else { throw XMLValue.Invalid() }
        }
        let offset = try cursor.zoneOffsetSeconds()
        guard cursor.atEnd, year >= 1, (1...12).contains(month), (1...daysIn(month: month, year: year)).contains(day),
              hour < 24, minute < 60, second < 60 else { throw XMLValue.Invalid() }
        let days = daysFromCivil(year: year, month: month, day: day) + daysFromYearOneToUnixEpoch
        return KDBXTimestamp(secondsSinceYearOne: days * 86_400 + hour * 3_600 + minute * 60 + second - offset)
    }

    private static func daysIn(month: Int64, year: Int64) -> Int64 {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][Int(month - 1)]
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date (H. Hinnant, "chrono-Compatible Low-Level Date Algorithms",
    /// `days_from_civil`, https://howardhinnant.github.io/date_algorithms.html).
    private static func daysFromCivil(year: Int64, month: Int64, day: Int64) -> Int64 {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    private struct Cursor {
        let bytes: [UInt8]
        var index = 0

        var atEnd: Bool { index == bytes.count }

        mutating func skip(_ character: Unicode.Scalar) -> Bool {
            guard index < bytes.count, bytes[index] == UInt8(ascii: character) else { return false }
            index += 1
            return true
        }

        mutating func number(digits: Int, after separator: Unicode.Scalar? = nil) throws(XMLValue.Invalid) -> Int64 {
            if let separator, !skip(separator) { throw XMLValue.Invalid() }
            guard index + digits <= bytes.count else { throw XMLValue.Invalid() }
            var value: Int64 = 0
            for byte in bytes[index..<(index + digits)] {
                guard (0x30...0x39).contains(byte) else { throw XMLValue.Invalid() }
                value = value * 10 + Int64(byte - 0x30)
            }
            index += digits
            return value
        }

        mutating func skipDigits() -> Int {
            let start = index
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
            return index - start
        }

        /// "Z", "±hh:mm" or nothing; the offset to subtract to get UTC.
        mutating func zoneOffsetSeconds() throws(XMLValue.Invalid) -> Int64 {
            if atEnd || skip("Z") { return 0 }
            let sign: Int64 = skip("+") ? 1 : (skip("-") ? -1 : 0)
            guard sign != 0 else { throw XMLValue.Invalid() }
            let hours = try number(digits: 2), minutes = try number(digits: 2, after: ":")
            guard hours <= 14, minutes < 60 else { throw XMLValue.Invalid() }
            return sign * (hours * 3_600 + minutes * 60)
        }
    }
}
