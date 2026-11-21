import CoreGraphics
@testable import PlayerKit
import Testing

/// The grid's sounding tile shows a speaker, crossed out while muted; the tile in front and a single stream show only
/// the muted speaker; nothing shows in the mini player.
@MainActor
struct AudioBadgeTests {
    private let one = TileID()
    private let two = TileID()

    private func context(_ mode: MultiViewMode, audible: Bool, foreground: Bool = false,
                         presentation: PlayerPresentation = .full) -> TileOverlayContext {
        TileOverlayContext(placement: TilePlacement(frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                                                    isForeground: foreground),
                           mode: mode, presentation: presentation, isFocused: audible, isAudible: audible)
    }

    @Test func theGridsSoundingTileShowsItsMute() {
        #expect(AudioBadge(context: context(.grid(focused: one), audible: true), isMuted: false) == .sounding)
        #expect(AudioBadge(context: context(.grid(focused: one), audible: true), isMuted: true) == .muted)
        #expect(AudioBadge(context: context(.grid(focused: one), audible: false), isMuted: true) == nil)
    }

    @Test func theFrontTileAndASingleStreamShowOnlyMuted() {
        let front = context(.foreground(one), audible: true, foreground: true)
        #expect(AudioBadge(context: front, isMuted: true) == .muted)
        #expect(AudioBadge(context: front, isMuted: false) == nil)
        #expect(AudioBadge(context: context(.foreground(one), audible: false), isMuted: true) == nil)
        #expect(AudioBadge(context: context(.single(two), audible: true), isMuted: true) == .muted)
        #expect(AudioBadge(context: context(.single(two), audible: true), isMuted: false) == nil)
        #expect(AudioBadge(context: context(.single(two), audible: true, presentation: .mini), isMuted: true) == nil)
    }
}
