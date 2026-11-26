//
//  PSIPTests.swift
//  MPEGTSTests
//
//  ATSC PSIP through the reader: the Master Guide Table leads to the event and text tables, the Virtual Channel
//  Table names the sources, the System Time Table sets the leap seconds, and titles and descriptions are read from
//  multiple string structures. Every table is synthetic.
//

import Foundation
import Testing
@testable import MPEGTS

struct PSIPTests {
    static let eventPID: UInt16 = 0x1D00
    static let textPID: UInt16 = 0x1E00
    /// 2026-11-21 20:00:00 UTC in GPS seconds, with 18 leap seconds.
    static let startGPS = 1_795_291_200 - 315_964_800 + 18

    // MARK: - Building tables

    /// A multiple string structure with one uncompressed segment per language.
    static func text(_ strings: [(language: String, text: String)], mode: UInt8 = 0x00,
                     compression: UInt8 = 0) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(strings.count)]
        for (language, text) in strings {
            let payload: [UInt8] = mode == 0x3F
                ? text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
                : text.utf16.map { UInt8($0 & 0xFF) }
            bytes += Array(language.utf8) + [1, compression, mode, UInt8(payload.count)] + payload
        }
        return bytes
    }

    static func guideTable(_ tables: [(type: UInt16, pid: UInt16)]) -> [UInt8] {
        var writer = BitWriter()
        writer.write(0, bits: 8) // protocol_version
        writer.write(tables.count, bits: 16)
        for table in tables {
            writer.write(Int(table.type), bits: 16)
            writer.write(0b111, bits: 3)
            writer.write(Int(table.pid), bits: 13)
            writer.write(0b111, bits: 3)
            writer.write(1, bits: 5)
            writer.write(100, bits: 32)
            writer.write(0b1111, bits: 4)
            writer.write(0, bits: 12)
        }
        writer.write(0b1111, bits: 4)
        writer.write(0, bits: 12)
        return PSIFixtures.longSection(tableID: 0xC7, tableIDExtension: 0, body: writer.finish())
    }

    struct Channel {
        var major: Int
        var minor: Int
        var name: String
        var source: Int
        var hidden = false
    }

    struct Event {
        var id: Int
        var start: Int
        var length: Int
        var title: [UInt8]
        var hasText = false
    }

    static func channels(_ list: [Channel]) -> [UInt8] {
        var writer = BitWriter()
        writer.write(0, bits: 8)
        writer.write(list.count, bits: 8)
        for channel in list {
            let name = Array(channel.name.utf16.prefix(7))
            for index in 0..<7 { writer.write(index < name.count ? Int(name[index]) : 0, bits: 16) }
            writer.write(0b1111, bits: 4)
            writer.write(channel.major, bits: 10)
            writer.write(channel.minor, bits: 10)
            writer.write(4, bits: 8) // modulation: 8-VSB
            writer.write(0, bits: 32)
            writer.write(0x0801, bits: 16)
            writer.write(channel.minor, bits: 16) // program_number
            writer.write(0, bits: 2)
            writer.write(0, bits: 1)
            writer.write(channel.hidden ? 1 : 0, bits: 1)
            writer.write(0b11, bits: 2)
            writer.write(0, bits: 1)
            writer.write(0b111, bits: 3)
            writer.write(2, bits: 6)
            writer.write(channel.source, bits: 16)
            writer.write(0b111111, bits: 6)
            writer.write(0, bits: 10)
        }
        writer.write(0b111111, bits: 6)
        writer.write(0, bits: 10)
        return PSIFixtures.longSection(tableID: 0xC8, tableIDExtension: 0x0801, body: writer.finish())
    }

    static func systemTime(utcOffset: Int) -> [UInt8] {
        var writer = BitWriter()
        writer.write(0, bits: 8)
        writer.write(startGPS, bits: 32)
        writer.write(utcOffset, bits: 8)
        writer.write(0, bits: 16)
        return PSIFixtures.longSection(tableID: 0xCD, tableIDExtension: 0, body: writer.finish())
    }

    static func events(source: Int, _ list: [Event]) -> [UInt8] {
        var body: [UInt8] = [0, UInt8(list.count)]
        for event in list {
            var writer = BitWriter()
            writer.write(0b11, bits: 2)
            writer.write(event.id, bits: 14)
            writer.write(event.start, bits: 32)
            writer.write(0b11, bits: 2)
            writer.write(event.hasText ? 1 : 0, bits: 2)
            writer.write(event.length, bits: 20)
            writer.write(event.title.count, bits: 8)
            body += writer.finish() + event.title + [0xF0, 0x00]
        }
        return PSIFixtures.longSection(tableID: 0xCB, tableIDExtension: UInt16(source), body: body)
    }

    static func extendedText(source: Int, event: Int, _ message: [UInt8]) -> [UInt8] {
        var writer = BitWriter()
        writer.write(0, bits: 8)
        writer.write(source, bits: 16)
        writer.write(event, bits: 14)
        writer.write(0b10, bits: 2)
        return PSIFixtures.longSection(tableID: 0xCC, tableIDExtension: 0, body: writer.finish() + message)
    }

    /// A multiplex with two channels (and a hidden one), one of them with two events and a description.
    static func multiplex(utcOffset: Int? = 18, title: [UInt8]? = nil) -> [UInt8] {
        var writer = TSWriter()
        writer.section(pid: 0x1FFB, guideTable([(0x0000, 0x1FFB), (0x0100, eventPID), (0x0200, textPID)]))
        writer.section(pid: 0x1FFB, channels([
            Channel(major: 9, minor: 1, name: "KDDD-HD", source: 1),
            Channel(major: 9, minor: 2, name: "KDDD-SD", source: 2),
            Channel(major: 9, minor: 9, name: "DATA", source: 3, hidden: true)
        ]))
        if let utcOffset { writer.section(pid: 0x1FFB, systemTime(utcOffset: utcOffset)) }
        let news = title ?? text([("eng", "Evening News"), ("spa", "Noticias")])
        writer.section(pid: eventPID, events(source: 1, [
            Event(id: 11, start: startGPS + 3600, length: 1800, title: text([("eng", "Late Show")])),
            Event(id: 10, start: startGPS, length: 3600, title: news, hasText: true)
        ]))
        writer.section(pid: textPID, extendedText(source: 1, event: 10, text([("eng", "Tonight's headlines.")])))
        for _ in 0..<2 {
            writer.packetize(pid: 0x1FFF, payload: [UInt8](repeating: 0xFF, count: 184), unitStart: false)
        }
        return writer.bytes
    }

    static func read(_ bytes: [UInt8], chunk: Int? = nil) -> PSIPReader {
        var reader = PSIPReader()
        var index = 0
        let size = chunk ?? max(bytes.count, 1)
        while index < bytes.count {
            reader.feed(Data(bytes[index..<min(index + size, bytes.count)]))
            index += size
        }
        return reader
    }

    // MARK: - Tests

    @Test func aMultiplexGivesItsChannelsAndTheirProgramsInOrder() throws {
        let reader = Self.read(Self.multiplex())
        #expect(reader.channels.map(\.guideNumber) == ["9.1", "9.2"])
        #expect(reader.channels.first?.shortName == "KDDD-HD")
        #expect(reader.utcOffset == 18)
        #expect(reader.malformedSections == 0)
        let listing = try #require(reader.listings().first)
        #expect(listing.programs.map(\.title) == ["Evening News", "Late Show"])
        let news = listing.programs[0]
        #expect(news.start == Date(timeIntervalSince1970: 1_795_291_200))
        #expect(news.end == Date(timeIntervalSince1970: 1_795_294_800))
        #expect(news.summary == "Tonight's headlines.")
        #expect(listing.programs[1].summary == nil)
        #expect(reader.listings()[1].programs.isEmpty)
        #expect(reader.listings(preferring: "spa").first?.programs.first?.title == "Noticias")
    }

    @Test func packetsCutAnywhereReadTheSame() {
        let whole = Self.read(Self.multiplex())
        for chunk in [1, 7, 187, 189, 500] {
            #expect(Self.read(Self.multiplex(), chunk: chunk).listings() == whole.listings(), "chunks of \(chunk)")
        }
        // Junk before the first packet is skipped.
        #expect(Self.read([0x00, 0x47, 0x12] + Self.multiplex()).listings() == whole.listings())
    }

    @Test func withoutASystemTimeTableTheLeapSecondsDefault() {
        let reader = Self.read(Self.multiplex(utcOffset: nil))
        #expect(reader.utcOffset == nil)
        #expect(reader.listings().first?.programs.first?.start == Date(timeIntervalSince1970: 1_795_291_200))
        let earlier = Self.read(Self.multiplex(utcOffset: 17))
        #expect(earlier.listings().first?.programs.first?.start == Date(timeIntervalSince1970: 1_795_291_201))
    }

    @Test func utf16TitlesAreReadAndCompressedOnesAreCountedAndLeftOut() {
        let wide = Self.read(Self.multiplex(title: Self.text([("eng", "Café ☕ Hour")], mode: 0x3F)))
        #expect(wide.listings().first?.programs.first?.title == "Café ☕ Hour")
        #expect(wide.undecodedTexts == 0)
        let packed = Self.read(Self.multiplex(title: Self.text([("eng", "xx")], compression: 1)))
        #expect(packed.listings().first?.programs.map(\.title) == ["Late Show"])
        #expect(packed.undecodedTexts == 1)
    }

    @Test func aSectionWithABadChecksumIsDropped() {
        var bytes = Self.multiplex()
        // Flip a byte of the EIT's title, in the fourth packet.
        bytes[188 * 3 + 40] ^= 0xFF
        let reader = Self.read(bytes)
        #expect(reader.malformedSections == 1)
        #expect(reader.eventCount == 0)
        #expect(reader.channels.count == 2)
    }

    @Test func aMultipleStringStructureCutShortKeepsWhatCameBefore() {
        let whole = Self.text([("eng", "One"), ("spa", "Dos")])
        #expect(ATSCText.strings(whole).map(\.text) == ["One", "Dos"])
        #expect(ATSCText.strings(Array(whole.dropLast(2))).map(\.text) == ["One"])
        #expect(ATSCText.strings([]).isEmpty)
        #expect(ATSCText.strings([3]).isEmpty)
    }

    @Test func eventsBeyondTheSectionsEndAreNotRead() {
        // Says five events, holds one.
        let only = Event(id: 10, start: Self.startGPS, length: 3600, title: Self.text([("eng", "Only")]))
        var section = Self.events(source: 1, [only])
        section[9] = 5
        let body = Array(section.dropLast(4))
        let crc = ReferenceCRC.crc32MPEG2(body)
        let fixed = body + [UInt8(crc >> 24), UInt8((crc >> 16) & 0xFF), UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)]
        let events = fixed.withUnsafeBufferPointer { PSIPParser.events($0, sourceID: 1) }
        #expect(events.map(\.eventID) == [10])
    }
}
