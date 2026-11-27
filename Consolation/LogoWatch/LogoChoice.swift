//
//  LogoChoice.swift
//  Consolation
//
//  One logo in Logo Watch's picker: what the detector found and a picture of it, cut from the frame on screen when
//  the detection ended (or drawn in grey from the detector's own copy when no frame could be read). The picture
//  lives in memory while the picker is up and is never saved.
//

import CoreGraphics
import CoreVideo
import Foundation
import PlaybackKit
import VideoToolbox

nonisolated struct LogoChoice: Identifiable, Equatable, @unchecked Sendable {
    // @unchecked: CGImage is immutable.
    let template: LogoTemplate
    let image: CGImage?

    var id: UUID { template.id }

    /// The logo's width over its height on screen.
    var aspectRatio: CGFloat {
        template.rect.height > 0 ? template.rect.width / template.rect.height : 1
    }

    /// A logo just found: cut from `frame`, or the detector's own grey copy.
    init(candidate: LogoCandidate, frame: CGImage?) {
        template = candidate.template
        image = frame.flatMap { Self.crop($0, to: candidate.template) } ?? Self.greyImage(of: candidate.preview)
    }

    /// A saved logo: what is in its box in `frame` now, or the outline of its edges.
    init(template: LogoTemplate, frame: CGImage?) {
        self.template = template
        image = frame.flatMap { Self.crop($0, to: template) } ?? Self.outline(of: template)
    }

    static func == (lhs: LogoChoice, rhs: LogoChoice) -> Bool {
        lhs.template == rhs.template
    }

    static func image(of buffer: CVPixelBuffer) -> CGImage? {
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image
    }

    /// The logo's box, cut from a whole frame (which may be another size than the frame the logo was learned in).
    private static func crop(_ frame: CGImage, to template: LogoTemplate) -> CGImage? {
        let learned = template.learnedFrameSize
        guard learned.width > 0, learned.height > 0 else { return nil }
        let scaleX = CGFloat(frame.width) / learned.width
        let scaleY = CGFloat(frame.height) / learned.height
        let rect = template.rect
        return frame.cropping(to: CGRect(x: rect.minX * scaleX, y: rect.minY * scaleY, width: rect.width * scaleX,
                                         height: rect.height * scaleY).integral)
    }

    /// One field of luma as a grey image (half the logo's height; the picker stretches it).
    private static func greyImage(of patch: LumaPatch) -> CGImage? {
        guard patch.width > 0, patch.height > 0, patch.bytes.count >= patch.width * patch.height,
              let provider = CGDataProvider(data: patch.bytes as CFData) else { return nil }
        return CGImage(width: patch.width, height: patch.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: patch.width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// A saved logo's steady edges in white on black (one field: half the logo's height; the picker stretches it).
    private static func outline(of template: LogoTemplate) -> CGImage? {
        let count = template.maskWidth * template.maskRows
        guard count > 0 else { return nil }
        let bytes = Data((0..<count).map { index in
            LogoTemplate.isSet(template.horizontalMask, index) || LogoTemplate.isSet(template.verticalMask, index)
                ? UInt8(230) : UInt8(0)
        })
        return greyImage(of: LumaPatch(rect: template.rect, width: template.maskWidth, height: template.maskRows,
                                       bytes: bytes))
    }

    #if DEBUG
    /// Three made-up logos for UI tests: striped grey boxes.
    static var standIns: [LogoChoice] {
        (0..<3).map { index in
            let (width, rows) = (64 + index * 16, 24)
            let bytes = Data((0..<(width * rows)).map { UInt8(($0 % width / 8 + index) % 2 == 0 ? 220 : 60) })
            let rect = CGRect(x: 100 * (index + 1), y: 40, width: width, height: rows * 2)
            let template = LogoTemplate(rect: rect, learnedFrameSize: CGSize(width: 1280, height: 720),
                                        horizontal: [UInt8](repeating: 1, count: width * rows),
                                        vertical: [UInt8](repeating: 0, count: width * rows),
                                        learnedMedianContrast: 0.5)
            let preview = LumaPatch(rect: rect, width: width, height: rows, bytes: bytes)
            return LogoChoice(candidate: LogoCandidate(template: template, preview: preview, score: 1), frame: nil)
        }
    }
    #endif
}
