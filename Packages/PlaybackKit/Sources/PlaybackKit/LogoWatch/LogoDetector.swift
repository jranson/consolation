//
//  LogoDetector.swift
//  PlaybackKit
//
//  Finds logos without being shown where they are: it takes whole pictures (one field of luma, about two a second)
//  and counts, pixel by pixel, how often each edge is there. While the program cuts from shot to shot, the picture's
//  own edges come and go, and what stays is what is drawn over it: a network or league logo, a score box. Once
//  enough pictures are in (`isComplete`), `candidates()` groups the steady edges into boxes and learns a
//  `LogoTemplate` for each, best first. Only the edge counts and the last few pictures are kept, in memory.
//

import CoreGraphics
import Foundation

/// A logo the detector found: its template, and a picture of it to show the user (never saved).
nonisolated public struct LogoCandidate: Sendable, Identifiable, Equatable {
    public var id: UUID { template.id }
    public var template: LogoTemplate
    /// One field of luma around the logo, from the picture it showed best in.
    public var preview: LumaPatch
    public var score: Double

    public init(template: LogoTemplate, preview: LumaPatch, score: Double) {
        self.template = template
        self.preview = preview
        self.score = score
    }
}

nonisolated public struct LogoDetector: Sendable {
    public struct Settings: Sendable {
        /// The fewest pictures before the detector may finish (10 s at two a second).
        public var minimumSamples = 20
        /// The most it takes (30 s).
        public var maximumSamples = 60
        /// An edge is steady when this share of the pictures has it.
        public var steadyShare = 0.9
        /// The detector finishes early once no more than this share of the picture is steady: the shots have
        /// changed enough to leave only what is drawn over them.
        public var settledShare = 0.015
        /// Pictures kept for learning and previews (about 1 MB each for 1080 lines).
        public var keptPictures = 10
        public var maximumCandidates = 8

        public init() {}
    }

    public let settings: Settings
    public private(set) var sampleCount = 0
    var width = 0
    var height = 0
    var frameSize = CGSize.zero
    /// How many pictures had a horizontal (vertical) edge at each pixel.
    var across: [UInt16] = []
    var down: [UInt16] = []
    var recent: [LumaPatch] = []
    private var steadyHistory: [Int] = []

    public init(settings: Settings = Settings()) {
        self.settings = settings
    }

    /// The request that feeds the detector: the whole picture.
    public static let request = FrameTapRequest(regions: [CGRect(x: 0, y: 0, width: 1, height: 1)],
                                                samplesPerSecond: 2, margin: 0)

    /// 0...1: how far along the detector is, at worst (it may finish from `minimumSamples` on).
    public var progress: Double {
        isComplete ? 1 : min(1, Double(sampleCount) / Double(max(1, settings.maximumSamples)))
    }

    /// Enough pictures are in.
    public var isComplete: Bool {
        guard sampleCount >= settings.minimumSamples else { return false }
        if sampleCount >= settings.maximumSamples { return true }
        guard let steady = steadyHistory.last, steadyHistory.count >= Self.settleSpan else { return false }
        let before = steadyHistory[steadyHistory.count - Self.settleSpan]
        let isSettled = Double(before - steady) <= 0.03 * Double(max(steady, 1))
        return isSettled && Double(steady) <= settings.settledShare * Double(width * height)
    }

    /// The steady-edge count must hold over this many pictures (3 s).
    static let settleSpan = 6

    /// How many of the pictures an edge must be in to count as steady.
    var steadyCount: Int {
        max(1, Int((settings.steadyShare * Double(sampleCount)).rounded(.up)))
    }

    /// Takes one whole picture. A picture of another size (the stream changed resolution) starts over.
    public mutating func add(_ sample: FrameTapSample) {
        guard let patch = sample.patches.first, patch.width > 0, patch.height > 0, patch.rect.minX == 0,
              patch.rect.minY == 0 else { return }
        if patch.width != width || patch.height != height {
            width = patch.width
            height = patch.height
            across = [UInt16](repeating: 0, count: width * height)
            down = [UInt16](repeating: 0, count: width * height)
            recent = []
            steadyHistory = []
            sampleCount = 0
        }
        frameSize = sample.frameSize
        let edges = EdgeMap(patch)
        sampleCount += 1
        let wanted = UInt16(clamping: steadyCount)
        var steady = 0
        across.withUnsafeMutableBufferPointer { across in
            down.withUnsafeMutableBufferPointer { down in
                for index in 0..<(width * height) {
                    across[index] &+= UInt16(edges.horizontal[index])
                    down[index] &+= UInt16(edges.vertical[index])
                    if across[index] >= wanted || down[index] >= wanted { steady += 1 }
                }
            }
        }
        steadyHistory.append(steady)
        recent.append(patch)
        if recent.count > settings.keptPictures { recent.removeFirst() }
    }
}
