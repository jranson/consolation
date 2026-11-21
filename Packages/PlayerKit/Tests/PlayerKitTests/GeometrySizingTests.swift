import CoreGraphics
@testable import PlayerKit
import Testing

/// Apple TV's grid with gaps half the spacing it is sized with keeps its height and grows its tiles; the tile in front
/// is 5% bigger but never closer than the minimum inset to an edge.
struct GeometrySizingTests {
    let tvSize = CGSize(width: 1920, height: 1080)
    let roomy = MultiViewMetrics(spacing: 40, padding: 60)
    let tight = MultiViewMetrics(spacing: 20, sizingSpacing: 40, padding: 60)

    private func bounds(_ cells: [CGRect]) -> CGRect {
        cells.dropFirst().reduce(cells[0]) { $0.union($1) }
    }

    @Test(arguments: 2...9)
    func tighterGapsKeepTheGridHeightAndGrowTheTiles(count: Int) {
        let before = MultiViewGeometry.cellFrames(count: count, in: tvSize, metrics: roomy)
        let after = MultiViewGeometry.cellFrames(count: count, in: tvSize, metrics: tight)
        let rows = MultiViewGeometry.shape(count: count, container: tvSize).rows
        #expect(bounds(after).height <= bounds(before).height + 0.01)
        if rows > 1 {
            #expect(after[0].height > before[0].height)
        }
        for (index, cell) in after.enumerated() {
            #expect(abs(cell.width / cell.height - 16 / 9) < 0.001)
            // Wider by at most half the padding past each side.
            #expect(CGRect(origin: .zero, size: tvSize).insetBy(dx: 30 - 0.01, dy: 60 - 0.01).contains(cell))
            for other in after[(index + 1)...] { #expect(cell.intersection(other).width < 0.01) }
        }
    }

    @Test func gridsSizedWithTheirOwnGapsAreUnchanged() {
        let plain = MultiViewMetrics(spacing: 16, padding: 16)
        var same = plain
        same.sizingSpacing = 16
        for count in 1...9 {
            #expect(MultiViewGeometry.cellFrames(count: count, in: tvSize, metrics: plain)
                == MultiViewGeometry.cellFrames(count: count, in: tvSize, metrics: same))
        }
    }

    @Test(arguments: [CGSize(width: 1920, height: 1080), CGSize(width: 1180, height: 820),
                      CGSize(width: 390, height: 844), CGSize(width: 320, height: 180)])
    func theFrontTileIsBiggerButStaysOnScreen(container: CGSize) {
        let base = MultiViewGeometry.foregroundFrame(in: container, metrics: MultiViewMetrics())
        let grown = MultiViewGeometry.foregroundFrame(in: container, metrics: MultiViewMetrics(foregroundScale: 1.05))
        #expect(grown.width >= base.width - 0.01)
        #expect(grown.width <= base.width * 1.05 + 0.01)
        #expect(abs(grown.width / grown.height - 16 / 9) < 0.001)
        #expect(CGRect(origin: .zero, size: container).insetBy(dx: 24 - 0.01, dy: 24 - 0.01).contains(grown))
        #expect(abs(grown.midX - container.width / 2) < 0.01)
    }

    @Test func onATVTheFrontTileIsFivePercentBigger() {
        let grown = MultiViewGeometry.foregroundFrame(in: tvSize, metrics: MultiViewMetrics(foregroundScale: 1.05))
        #expect(abs(grown.width - 1728 * 1.05) < 0.01)
    }
}
