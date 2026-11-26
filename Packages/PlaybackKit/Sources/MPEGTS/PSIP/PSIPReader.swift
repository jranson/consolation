//
//  PSIPReader.swift
//  MPEGTS
//
//  Collects the guide a full ATSC multiplex carries (A/65 PSIP): feed it the multiplex's transport packets and it
//  follows the Master Guide Table to the event and text tables, keeping each channel's events with their titles and
//  descriptions. A single program's stream carries no PSIP, so this needs the whole multiplex. It keeps bounded
//  state, so a broken or hostile stream can't grow it.
//

import Foundation

/// One programme a multiplex announced.
nonisolated public struct PSIPProgram: Hashable, Sendable {
    public var eventID: UInt16
    public var title: String
    public var summary: String?
    public var start: Date
    public var end: Date
}

/// A channel of the multiplex and what it announced, in start order.
nonisolated public struct PSIPListing: Hashable, Sendable {
    public var channel: PSIPChannel
    public var programs: [PSIPProgram]
}

nonisolated public struct PSIPReader: Sendable {
    /// The leap seconds between GPS and UTC until the stream's own System Time Table says (18 since 2017).
    public static let defaultUTCOffset = 18
    static let maximumEvents = 8192
    static let maximumChannels = 256
    static let maximumTablePIDs = 512

    /// The multiplex's channels, from its Virtual Channel Table.
    public private(set) var channels: [PSIPChannel] = []
    /// GPS minus UTC in seconds, from the System Time Table.
    public private(set) var utcOffset: Int?
    /// Sections that failed their CRC or their bounds.
    public private(set) var malformedSections = 0
    /// Titles or descriptions that used a compression this reader doesn't decode (Huffman).
    public private(set) var undecodedTexts = 0

    private var events: [UInt32: PSIPEvent] = [:]
    private var texts: [UInt32: [ATSCString]] = [:]
    /// The PIDs the MGT said carry event or text tables.
    private var tablePIDs: Set<UInt16> = []
    private var assemblers: [UInt16: SectionAssembler] = [:]
    /// The tail of a chunk that ended inside a packet.
    private var carry: [UInt8] = []

    public init() {}

    /// How many events have been read.
    public var eventCount: Int { events.count }
    /// How many of them have a description.
    public var descriptionCount: Int { texts.count }

    public mutating func feed(_ data: Data) {
        data.withUnsafeBytes { feed($0) }
    }

    /// Adds a chunk of the multiplex, cut anywhere.
    public mutating func feed(_ bytes: UnsafeRawBufferPointer) {
        let size = 188
        var buffer = carry
        buffer.append(contentsOf: bytes)
        var index = 0
        buffer.withUnsafeBufferPointer { all in
            while index + size <= all.count {
                // A packet starts with the sync byte, and so does the next one.
                guard all[index] == 0x47, index + size >= all.count || all[index + size] == 0x47 else {
                    index += 1
                    continue
                }
                packet(UnsafeBufferPointer(rebasing: all[index..<(index + size)]))
                index += size
            }
        }
        carry = Array(buffer[index...])
    }

    private mutating func packet(_ packet: UnsafeBufferPointer<UInt8>) {
        // No transport errors, not scrambled, and a payload.
        guard (packet[1] & 0x80) == 0, (packet[3] & 0xC0) == 0, (packet[3] & 0x10) != 0 else { return }
        let pid = ByteField.u13(packet[1], packet[2])
        guard pid == PSIPParser.basePID || tablePIDs.contains(pid) else { return }
        var offset = 4
        if (packet[3] & 0x20) != 0 { offset += 1 + Int(packet[4]) }
        guard offset < packet.count else { return }
        var assembler = assemblers[pid] ?? {
            var made = SectionAssembler()
            made.maximumSize = PSIPParser.maximumSectionSize
            return made
        }()
        let payload = UnsafeBufferPointer(rebasing: packet[offset...])
        let sections = assembler.push(payload, unitStart: (packet[1] & 0x40) != 0, malformed: &malformedSections)
        assemblers[pid] = assembler
        for section in sections {
            section.withUnsafeBufferPointer { read($0) }
        }
    }

    private mutating func read(_ section: UnsafeBufferPointer<UInt8>) {
        guard let header = PSIPParser.header(section) else {
            malformedSections += 1
            return
        }
        guard header.isCurrent else { return }
        switch header.tableID {
        case PSIPTableID.guideTable:
            let pids = PSIPParser.tableList(section)
                .filter { $0.eventTableIndex != nil || $0.textTableIndex != nil }
                .map(\.pid)
            tablePIDs = Set(pids.prefix(Self.maximumTablePIDs))
            assemblers = assemblers.filter { $0.key == PSIPParser.basePID || tablePIDs.contains($0.key) }
        case PSIPTableID.terrestrialChannels, PSIPTableID.cableChannels:
            for channel in PSIPParser.channels(section) where !channel.isHidden {
                channels.removeAll { $0.sourceID == channel.sourceID }
                if channels.count < Self.maximumChannels { channels.append(channel) }
            }
        case PSIPTableID.systemTime:
            utcOffset = PSIPParser.systemTime(section)?.utcOffset
        case PSIPTableID.eventInformation:
            for event in PSIPParser.events(section, sourceID: header.tableIDExtension) {
                if event.title.contains(where: { !$0.isComplete }) { undecodedTexts += 1 }
                store(event)
            }
        case PSIPTableID.extendedText:
            guard let message = PSIPParser.extendedText(section), let eventID = message.eventID else { return }
            if message.text.contains(where: { !$0.isComplete }) { undecodedTexts += 1 }
            if texts.count < Self.maximumEvents { texts[Self.key(message.sourceID, eventID)] = message.text }
        default:
            break
        }
    }

    private mutating func store(_ event: PSIPEvent) {
        let key = Self.key(event.sourceID, event.eventID)
        if events[key] == nil, events.count >= Self.maximumEvents {
            // Full: the event that started longest ago makes room.
            guard let oldest = events.min(by: { $0.value.startGPS < $1.value.startGPS }) else { return }
            events[oldest.key] = nil
            texts[oldest.key] = nil
        }
        events[key] = event
    }

    private static func key(_ sourceID: UInt16, _ eventID: UInt16) -> UInt32 {
        UInt32(sourceID) << 16 | UInt32(eventID)
    }

    /// Each channel's programmes, in start order, with times in UTC. A title in `language` is preferred. An event
    /// with no readable title is left out.
    public func listings(preferring language: String = "eng") -> [PSIPListing] {
        let leap = utcOffset ?? Self.defaultUTCOffset
        return channels.map { channel in
            let programs = events.values.filter { $0.sourceID == channel.sourceID }.compactMap { event in
                Self.program(event, text: texts[Self.key(event.sourceID, event.eventID)], leap: leap,
                             language: language)
            }
            return PSIPListing(channel: channel, programs: programs.sorted { $0.start < $1.start })
        }
    }

    private static func program(_ event: PSIPEvent, text: [ATSCString]?, leap: Int,
                                language: String) -> PSIPProgram? {
        guard let title = ATSCText.text(event.title, preferring: language), event.lengthSeconds > 0 else {
            return nil
        }
        let unix = PSIPParser.gpsEpoch + Int(event.startGPS) - leap
        let start = Date(timeIntervalSince1970: TimeInterval(unix))
        return PSIPProgram(eventID: event.eventID, title: title,
                           summary: text.flatMap { ATSCText.text($0, preferring: language) }, start: start,
                           end: start.addingTimeInterval(TimeInterval(event.lengthSeconds)))
    }
}
