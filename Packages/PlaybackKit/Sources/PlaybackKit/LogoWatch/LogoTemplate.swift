//
//  LogoTemplate.swift
//  PlaybackKit
//
//  What Logo Watch remembers about one logo: where it sits in the picture and which of its edges are steady (two
//  bitsets over one field of the region). No picture is stored. `LogoMatcher` scores a later picture against it.
//

import CoreGraphics
import Foundation

nonisolated public struct LogoTemplate: Codable, Sendable, Identifiable, Equatable {
    /// When a template says "this is a break".
    public enum Polarity: String, Codable, Sendable {
        /// A network or league logo: sound goes while it is gone.
        case muteWhenAbsent
        /// A break graphic: sound goes while it shows.
        case muteWhenPresent
    }

    public var id: UUID
    public var polarity: Polarity
    /// The logo's box in the pixels of the frame it was learned from (`minY` even, so its rows are field rows).
    public var rect: CGRect
    public var learnedFrameSize: CGSize
    public var maskWidth: Int
    /// Field rows.
    public var maskRows: Int
    /// Bitsets of `maskWidth * maskRows` bits, row by row: the steady horizontal and vertical edges.
    public var horizontalMask: Data
    public var verticalMask: Data
    /// The median contrast over the pictures it was learned from; sets the threshold.
    public var learnedMedianContrast: Double

    public init(id: UUID = UUID(), polarity: Polarity = .muteWhenAbsent, rect: CGRect, learnedFrameSize: CGSize,
                horizontal: [UInt8], vertical: [UInt8], learnedMedianContrast: Double = 0) {
        self.id = id
        self.polarity = polarity
        self.rect = rect
        self.learnedFrameSize = learnedFrameSize
        maskWidth = Int(rect.width)
        maskRows = (Int(rect.height) + 1) / 2
        horizontalMask = Self.bitset(horizontal)
        verticalMask = Self.bitset(vertical)
        self.learnedMedianContrast = learnedMedianContrast
    }

    /// The box normalized to the frame (0...1, origin top-left), for a `FrameTapRequest`.
    public var region: CGRect {
        guard learnedFrameSize.width > 0, learnedFrameSize.height > 0 else { return .zero }
        return CGRect(x: rect.minX / learnedFrameSize.width, y: rect.minY / learnedFrameSize.height,
                      width: rect.width / learnedFrameSize.width, height: rect.height / learnedFrameSize.height)
    }

    /// The logo counts as present at or above this contrast.
    public var threshold: Double {
        max(Self.minimumThreshold, Self.thresholdShare * learnedMedianContrast)
    }

    /// A logo that was gone counts as back at or above this contrast: most of what it showed when it was learned.
    /// A commercial's own picture, where its edges happen to fall on the logo's, reaches the lower `threshold`
    /// now and then (about 0.4 of a firm logo's contrast at most, on a broadcast), and each time would bring the
    /// sound back for a moment.
    public var returnThreshold: Double {
        max(threshold, Self.returnShare * learnedMedianContrast)
    }

    /// How many edges the masks hold.
    public var edgeCount: Int {
        Self.count(horizontalMask) + Self.count(verticalMask)
    }

    /// Low on purpose: a logo over a mixed background shows fewer of its edges than over the calm ones it was
    /// learned from, and a logo that is gone scores about 0.
    static let minimumThreshold = 0.1
    static let thresholdShare = 0.35
    static let returnShare = 0.5

    /// One bit per entry of `flags` (nonzero is set), least significant bit first.
    static func bitset(_ flags: [UInt8]) -> Data {
        var data = Data(count: (flags.count + 7) / 8)
        for (index, flag) in flags.enumerated() where flag != 0 {
            data[index / 8] |= 1 << UInt8(index % 8)
        }
        return data
    }

    public static func isSet(_ data: Data, _ index: Int) -> Bool {
        let byte = index / 8
        guard byte < data.count else { return false }
        return data[data.startIndex + byte] & (1 << UInt8(index % 8)) != 0
    }

    private static func count(_ data: Data) -> Int {
        data.reduce(0) { $0 + $1.nonzeroBitCount }
    }
}
