//
//  ATSCText.swift
//  MPEGTS
//
//  ATSC A/65 §6.10, the multiple string structure: the text of PSIP titles and descriptions, as strings per
//  language, each made of segments with their own compression and mode. Uncompressed segments are read in the
//  Unicode modes (one byte per character with the mode as the high byte, and UTF-16). Huffman-compressed segments
//  (Annex C) and SCSU are not decoded: their strings come back incomplete, and `isComplete` says so.
//

import Foundation

/// One language's text from a multiple string structure.
nonisolated public struct ATSCString: Hashable, Sendable {
    /// ISO 639-2 code, lower case ("eng", "spa"); empty when the stream left it blank.
    public var language: String
    public var text: String
    /// False when a segment used a compression or mode this reader doesn't decode.
    public var isComplete: Bool
}

nonisolated public enum ATSCText {
    /// A structure's strings, in stream order. Anything cut short ends the list where it stops.
    public static func strings(_ bytes: UnsafeBufferPointer<UInt8>) -> [ATSCString] {
        guard let count = bytes.first else { return [] }
        var strings: [ATSCString] = []
        var index = 1
        for _ in 0..<Int(count) {
            guard index + 4 <= bytes.count else { break }
            let language = languageCode(bytes[index], bytes[index + 1], bytes[index + 2])
            let segments = Int(bytes[index + 3])
            index += 4
            var units: [UInt16] = []
            var isComplete = true
            for _ in 0..<segments {
                guard index + 3 <= bytes.count else { return strings }
                let compression = bytes[index]
                let mode = bytes[index + 1]
                let length = Int(bytes[index + 2])
                index += 3
                guard index + length <= bytes.count else { return strings }
                let segment = UnsafeBufferPointer(rebasing: bytes[index..<(index + length)])
                index += length
                if !append(segment, compression: compression, mode: mode, to: &units) { isComplete = false }
            }
            strings.append(ATSCString(language: language, text: String(utf16CodeUnits: units, count: units.count),
                                      isComplete: isComplete))
        }
        return strings
    }

    public static func strings(_ bytes: [UInt8]) -> [ATSCString] {
        bytes.withUnsafeBufferPointer { strings($0) }
    }

    /// The text in `language` (an ISO 639-2 code), else the first string's.
    public static func text(_ strings: [ATSCString], preferring language: String = "eng") -> String? {
        let pick = strings.first { $0.language == language && !$0.text.isEmpty } ?? strings.first { !$0.text.isEmpty }
        return pick?.text
    }

    /// Adds a segment's characters as UTF-16 code units; false when the segment can't be decoded.
    private static func append(_ segment: UnsafeBufferPointer<UInt8>, compression: UInt8, mode: UInt8,
                               to units: inout [UInt16]) -> Bool {
        guard compression == 0 else { return false }
        switch mode {
        case 0x3F:
            // UTF-16, big-endian.
            var index = 0
            while index + 1 < segment.count {
                units.append(UInt16(segment[index]) << 8 | UInt16(segment[index + 1]))
                index += 2
            }
            return true
        case 0x00...0x06, 0x09...0x0E, 0x10, 0x20...0x27, 0x30...0x33:
            // One byte per character; the mode is the high byte of its code point.
            for byte in segment { units.append(UInt16(mode) << 8 | UInt16(byte)) }
            return true
        default:
            return false
        }
    }

    private static func languageCode(_ first: UInt8, _ second: UInt8, _ third: UInt8) -> String {
        let letters = [first, second, third].filter { (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }
        guard letters.count == 3 else { return "" }
        return (String(bytes: letters, encoding: .ascii) ?? "").lowercased()
    }
}
