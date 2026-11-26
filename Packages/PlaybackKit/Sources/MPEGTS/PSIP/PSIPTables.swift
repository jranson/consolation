//
//  PSIPTables.swift
//  MPEGTS
//
//  ATSC A/65 PSIP tables, parsed from complete, CRC-checked sections: the Master Guide Table (where the event
//  tables are), the Virtual Channel Table (which source is which channel), the System Time Table (the GPS-to-UTC
//  offset), Event Information Tables (titles and times) and Extended Text Tables (descriptions). Every length is
//  checked against the section's bounds; a table that runs short keeps what was read before it did.
//

import Foundation

/// A virtual channel from the TVCT or CVCT.
nonisolated public struct PSIPChannel: Hashable, Sendable {
    public var major: Int
    public var minor: Int
    /// Up to seven characters, trailing padding removed.
    public var shortName: String
    public var transportStreamID: UInt16
    public var programNumber: UInt16
    /// What the event tables call this channel.
    public var sourceID: UInt16
    public var isHidden: Bool

    /// "9.1", as tuners number it.
    public var guideNumber: String { "\(major).\(minor)" }
}

/// One event from an EIT.
nonisolated public struct PSIPEvent: Hashable, Sendable {
    public var sourceID: UInt16
    public var eventID: UInt16
    /// Seconds since 1980-01-06 00:00:00 in GPS time (no leap seconds removed).
    public var startGPS: UInt32
    public var lengthSeconds: Int
    public var title: [ATSCString]
    /// An extended text message exists for it (in the ETT).
    public var hasExtendedText: Bool
}

/// An extended text message: which event of which source it describes (nil for a channel's own text), and the
/// text.
nonisolated struct PSIPExtendedText: Hashable, Sendable {
    var sourceID: UInt16
    var eventID: UInt16?
    var text: [ATSCString]
}

/// A table the MGT lists.
nonisolated struct PSIPTableReference: Hashable, Sendable {
    var type: UInt16
    var pid: UInt16

    /// EIT-0 … EIT-127, each three hours.
    var eventTableIndex: Int? { (0x0100...0x017F).contains(type) ? Int(type) - 0x0100 : nil }
    /// Event ETT-0 … ETT-127.
    var textTableIndex: Int? { (0x0200...0x027F).contains(type) ? Int(type) - 0x0200 : nil }
}

nonisolated enum PSIPTableID {
    static let guideTable: UInt8 = 0xC7
    static let terrestrialChannels: UInt8 = 0xC8
    static let cableChannels: UInt8 = 0xC9
    static let eventInformation: UInt8 = 0xCB
    static let extendedText: UInt8 = 0xCC
    static let systemTime: UInt8 = 0xCD
}

nonisolated enum PSIPParser {
    /// PSIP's base PID: the MGT, VCT, STT and RRT.
    static let basePID: UInt16 = 0x1FFB
    /// A private section may be 4096 bytes long.
    static let maximumSectionSize = 4096
    /// Seconds from the Unix epoch to the GPS epoch, 1980-01-06 00:00:00 UTC.
    static let gpsEpoch = 315_964_800

    /// The header of a complete long-form section that passes its CRC; nil otherwise. PSIP sections may be longer
    /// than a PAT's or PMT's, so this doesn't use `PSIParser.check`.
    static func header(_ section: UnsafeBufferPointer<UInt8>) -> PSIHeader? {
        // 8 header bytes, protocol_version, and the CRC.
        guard section.count >= 13, section.count <= maximumSectionSize, (section[1] & 0x80) != 0 else { return nil }
        let length = ByteField.u12(section[1], section[2])
        guard section.count == 3 + length, CRC32MPEG2.checksum(section) == 0 else { return nil }
        return PSIHeader(tableID: section[0], sectionLength: length,
                         tableIDExtension: UInt16(ByteField.u16(section[3], section[4])),
                         version: (section[5] >> 1) & 0x1F, isCurrent: (section[5] & 0x01) != 0,
                         sectionNumber: section[6], lastSectionNumber: section[7], crc: 0)
    }

    /// The tables an MGT (the table that says where the others are) lists.
    static func tableList(_ section: UnsafeBufferPointer<UInt8>) -> [PSIPTableReference] {
        let end = section.count - 4
        guard end >= 11 else { return [] }
        let count = ByteField.u16(section[9], section[10])
        var tables: [PSIPTableReference] = []
        var index = 11
        for _ in 0..<count {
            guard index + 11 <= end else { break }
            let type = UInt16(ByteField.u16(section[index], section[index + 1]))
            let pid = ByteField.u13(section[index + 2], section[index + 3])
            let descriptors = ByteField.u12(section[index + 9], section[index + 10])
            tables.append(PSIPTableReference(type: type, pid: pid))
            index += 11 + descriptors
        }
        return tables
    }

    /// The channels of a TVCT or CVCT section.
    static func channels(_ section: UnsafeBufferPointer<UInt8>) -> [PSIPChannel] {
        let end = section.count - 4
        guard end >= 10 else { return [] }
        let transportStreamID = UInt16(ByteField.u16(section[3], section[4]))
        var channels: [PSIPChannel] = []
        var index = 10
        for _ in 0..<Int(section[9]) {
            guard index + 32 <= end else { break }
            var name: [UInt16] = []
            for unit in 0..<7 {
                let code = UInt16(section[index + unit * 2]) << 8 | UInt16(section[index + unit * 2 + 1])
                if code != 0 { name.append(code) }
            }
            let major = (Int(section[index + 14] & 0x0F) << 6) | Int(section[index + 15] >> 2)
            let minor = (Int(section[index + 15] & 0x03) << 8) | Int(section[index + 16])
            let channelTSID = UInt16(ByteField.u16(section[index + 22], section[index + 23]))
            let descriptors = (Int(section[index + 30] & 0x03) << 8) | Int(section[index + 31])
            channels.append(PSIPChannel(
                major: major, minor: minor,
                shortName: String(utf16CodeUnits: name, count: name.count).trimmingTrailingSpaces(),
                transportStreamID: channelTSID == 0 ? transportStreamID : channelTSID,
                programNumber: UInt16(ByteField.u16(section[index + 24], section[index + 25])),
                sourceID: UInt16(ByteField.u16(section[index + 28], section[index + 29])),
                isHidden: (section[index + 26] & 0x10) != 0))
            index += 32 + descriptors
        }
        return channels
    }

    /// An STT's GPS time and the leap seconds between GPS and UTC.
    static func systemTime(_ section: UnsafeBufferPointer<UInt8>) -> (gps: UInt32, utcOffset: Int)? {
        guard section.count - 4 >= 14 else { return nil }
        return (u32(section, at: 9), Int(section[13]))
    }

    /// The events of an EIT section; its table_id_extension is their source.
    static func events(_ section: UnsafeBufferPointer<UInt8>, sourceID: UInt16) -> [PSIPEvent] {
        let end = section.count - 4
        guard end >= 10 else { return [] }
        var events: [PSIPEvent] = []
        var index = 10
        for _ in 0..<Int(section[9]) {
            guard index + 10 <= end else { break }
            let eventID = UInt16(section[index] & 0x3F) << 8 | UInt16(section[index + 1])
            let start = u32(section, at: index + 2)
            let location = (section[index + 6] >> 4) & 0x03
            let length = (Int(section[index + 6] & 0x0F) << 16) | (Int(section[index + 7]) << 8)
                | Int(section[index + 8])
            let titleLength = Int(section[index + 9])
            let titleStart = index + 10
            guard titleStart + titleLength + 2 <= end else { break }
            let titleEnd = titleStart + titleLength
            let title = ATSCText.strings(UnsafeBufferPointer(rebasing: section[titleStart..<titleEnd]))
            let descriptors = ByteField.u12(section[titleEnd], section[titleEnd + 1])
            events.append(PSIPEvent(sourceID: sourceID, eventID: eventID, startGPS: start, lengthSeconds: length,
                                    title: title, hasExtendedText: location != 0))
            index = titleStart + titleLength + 2 + descriptors
        }
        return events
    }

    /// An ETT section's message.
    static func extendedText(_ section: UnsafeBufferPointer<UInt8>) -> PSIPExtendedText? {
        let end = section.count - 4
        guard end >= 13 else { return nil }
        let identifier = u32(section, at: 9)
        let sourceID = UInt16(truncatingIfNeeded: identifier >> 16)
        let isEvent = (identifier & 0x03) == 0x02
        let eventID = isEvent ? UInt16(truncatingIfNeeded: (identifier & 0xFFFF) >> 2) : nil
        return PSIPExtendedText(sourceID: sourceID, eventID: eventID,
                                text: ATSCText.strings(UnsafeBufferPointer(rebasing: section[13..<end])))
    }

    private static func u32(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }
}

private extension String {
    nonisolated func trimmingTrailingSpaces() -> String {
        var text = self[...]
        while text.last == " " { text = text.dropLast() }
        return String(text)
    }
}
