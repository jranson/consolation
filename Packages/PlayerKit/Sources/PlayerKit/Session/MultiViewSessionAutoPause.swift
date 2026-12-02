//
//  MultiViewSessionAutoPause.swift
//  PlayerKit
//
//  "Pause When Not in Focus", per tile: a movie beside a live event holds its place while the live one has the sound,
//  and plays on when the sound comes back to it. It follows the audible tile rather than focus itself, so passing over
//  tiles on the way to another pauses nothing, and the picture pauses and resumes with the sound. Only video that can
//  wait: live video never pauses. A pause of the user's own is left alone.
//

import PlaybackKit

public extension MultiViewSession {
    /// Whether `tile` may have the option: what it plays isn't live, as the host or its stream says.
    func canPauseWhenInactive(_ tile: PlayerTile<Item>) -> Bool {
        canAutoPause(tile.item) && !tile.engine.streamInfo.isLive
    }

    /// Turns the option on or off for a tile. On, a tile without the sound pauses now; off, one it paused plays on.
    func setPausesWhenInactive(_ pauses: Bool, for tileID: TileID) {
        guard let tile = tile(tileID), tile.pausesWhenInactive != pauses else { return }
        tile.pausesWhenInactive = pauses
        if !pauses {
            endAutoPause(of: tile)
        } else if !tile.isActive {
            autoPause(tile)
        }
    }
}

extension MultiViewSession {
    /// Plays on the tile that now has the sound, and pauses the one that lost it once its sound has faded out.
    func syncAutoPause() {
        let audible = audibleTile
        for tile in tiles {
            if tile.id == audible {
                tile.isActive = true
                endAutoPause(of: tile)
            } else if tile.isActive, tile.id != soundingTile {
                tile.isActive = false
                if tile.pausesWhenInactive { autoPause(tile) }
            }
        }
    }

    /// Pauses `tile` for the option; one that isn't playing yet, once it does (so it has a picture to show).
    func autoPause(_ tile: PlayerTile<Item>) {
        tile.autoPauseTask?.cancel()
        tile.autoPauseTask = nil
        guard !tile.isShowingVideo else {
            pauseIfPlaying(tile)
            return
        }
        let timing = timing
        tile.autoPauseTask = Task { [weak self, weak tile] in
            while let waiting = tile, !waiting.isShowingVideo {
                guard !waiting.hasStopped, (try? await timing.sleep(timing.firstFramePoll)) != nil else { return }
            }
            guard !Task.isCancelled, let self, let tile else { return }
            tile.autoPauseTask = nil
            pauseIfPlaying(tile)
        }
    }

    private func pauseIfPlaying(_ tile: PlayerTile<Item>) {
        guard tile.engine.state == .playing, canPauseWhenInactive(tile) else { return }
        tile.engine.pause()
        tile.isAutoPaused = true
    }

    private func endAutoPause(of tile: PlayerTile<Item>) {
        let wasPaused = tile.isAutoPaused
        tile.releaseAutoPause()
        if wasPaused, tile.engine.state == .paused { tile.engine.resume() }
    }
}

public extension PlayerTile {
    /// The user's own play or pause of this tile takes over from the option, until the sound next leaves it.
    func releaseAutoPause() {
        autoPauseTask?.cancel()
        autoPauseTask = nil
        if isAutoPaused { isAutoPaused = false }
    }
}
