//
//  EdgeMap.swift
//  PlaybackKit
//
//  The edge bits of one field of luma: a pixel has a horizontal edge when the luma two pixels to its left and right
//  differ by at least `EdgeMap.level`, and a vertical edge when the luma two field rows above and below do. Edges
//  are relative differences, so they survive a translucent logo and brightness changes better than raw pixels.
//  Logo Watch learns which edges are steady (the logo) and counts how many of them a later picture still has.
//

import CoreGraphics
import Foundation

nonisolated struct EdgeMap: Sendable {
    /// Pixels (or field rows) to each side that an edge compares.
    static let radius = 2
    /// The least luma difference that counts as an edge.
    static let level = 6

    let width: Int
    let height: Int
    /// One byte per pixel, 1 where there is an edge; `width * height` each.
    private(set) var horizontal: [UInt8]
    private(set) var vertical: [UInt8]

    init(_ patch: LumaPatch) {
        width = patch.width
        height = patch.height
        let count = width * height
        var across = [UInt8](repeating: 0, count: count)
        var down = [UInt8](repeating: 0, count: count)
        let (columns, rows, radius, level) = (width, height, Self.radius, Self.level)
        guard patch.bytes.count >= count, columns > 2 * radius || rows > 2 * radius else {
            horizontal = across
            vertical = down
            return
        }
        patch.bytes.withUnsafeBytes { luma in
            across.withUnsafeMutableBufferPointer { across in
                down.withUnsafeMutableBufferPointer { down in
                    for row in 0..<rows {
                        let start = row * columns
                        if columns > 2 * radius {
                            for column in radius..<(columns - radius) {
                                let index = start + column
                                let difference = Int(luma[index - radius]) - Int(luma[index + radius])
                                if abs(difference) >= level { across[index] = 1 }
                            }
                        }
                        guard row >= radius, row < rows - radius else { continue }
                        let reach = radius * columns
                        for column in 0..<columns {
                            let index = start + column
                            let difference = Int(luma[index - reach]) - Int(luma[index + reach])
                            if abs(difference) >= level { down[index] = 1 }
                        }
                    }
                }
            }
        }
        horizontal = across
        vertical = down
    }
}

nonisolated extension LumaPatch {
    /// The part of this patch inside `rect` (frame pixels, even `minY`), or nil when `rect` isn't wholly inside it.
    func cropped(to rect: CGRect) -> LumaPatch? {
        let column = Int(rect.minX - self.rect.minX)
        let row = Int(rect.minY - self.rect.minY) / 2
        let columns = Int(rect.width)
        let rows = (Int(rect.height) + 1) / 2
        guard column >= 0, row >= 0, columns > 0, rows > 0, column + columns <= width, row + rows <= height
        else { return nil }
        var bytes = Data(capacity: columns * rows)
        self.bytes.withUnsafeBytes { source in
            for line in 0..<rows {
                let start = (row + line) * width + column
                bytes.append(contentsOf: source[start..<(start + columns)])
            }
        }
        return LumaPatch(rect: rect, width: columns, height: rows, bytes: bytes)
    }
}
