import PlaybackKit
@testable import PlayerKit
import Testing

/// "Pause When Not in Focus": a movie tile beside a live one.
struct AutoPauseTests {
    let shop = EngineShop()

    private struct Pair {
        let session: MultiViewSession<String>
        let movie: PlayerTile<String>
        let live: PlayerTile<String>
    }

    /// A movie and a live tile, with the sound on the live one.
    private func makePair(pausing: Bool = true) async throws -> Pair {
        let session = makeSession(canAutoPause: { $0 != "live" }, shop: shop)
        let movie = session.start("movie")
        let live = try await session.add("live")
        await session.settleAudio()
        session.setPausesWhenInactive(pausing, for: movie)
        return Pair(session: session, movie: try #require(session.tile(movie)),
                    live: try #require(session.tile(live)))
    }

    private func move(_ session: MultiViewSession<String>, to tile: PlayerTile<String>) async {
        session.focus(tile: tile.id)
        await session.settleAudio()
    }

    @Test func theMoviePausesWithoutTheSoundAndPlaysOnWithIt() async throws {
        let pair = try await makePair()
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        #expect(movie.isAutoPaused && movie.engine.state == .paused, "turned on without the sound: it pauses now")
        for _ in 0..<2 {
            await move(session, to: movie)
            #expect(!movie.isAutoPaused && movie.engine.state == .playing)
            #expect(live.engine.state == .playing, "the live tile never pauses")
            await move(session, to: live)
            #expect(movie.isAutoPaused && movie.engine.state == .paused)
        }
    }

    @Test func bringingATileForwardCountsToo() async throws {
        let pair = try await makePair()
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        session.select(movie.id)
        await session.settleAudio()
        #expect(movie.engine.state == .playing)
        session.cycleForeground(forward: true)
        await session.settleAudio()
        #expect(session.audibleTile == live.id)
        #expect(movie.engine.state == .paused)
    }

    @Test func passingOverTheTilePausesAndResumesNothing() async throws {
        let pair = try await makePair()
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        // Focus is off the movie again before the sound could follow it.
        session.focus(tile: movie.id)
        session.focus(tile: live.id)
        await session.settleAudio()
        #expect(movie.isAutoPaused && movie.engine.state == .paused)
    }

    @Test func liveVideoAndTilesWithoutTheOptionKeepPlaying() async throws {
        let pair = try await makePair(pausing: false)
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        #expect(movie.engine.state == .playing)
        #expect(session.canPauseWhenInactive(movie) && !session.canPauseWhenInactive(live))
        session.setPausesWhenInactive(true, for: live.id)
        await move(session, to: movie)
        #expect(live.engine.state == .playing)
        let engine = try #require(shop.last("movie"))
        engine.streamInfo.isLive = true
        #expect(!session.canPauseWhenInactive(movie), "its stream turned out to be live")
    }

    @Test func theUsersOwnPauseIsLeftAlone() async throws {
        let pair = try await makePair()
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        await move(session, to: movie)
        movie.engine.pause()
        await move(session, to: live)
        #expect(!movie.isAutoPaused)
        await move(session, to: movie)
        #expect(movie.engine.state == .paused, "the user paused it")
    }

    @Test func turningItOffPlaysOn() async throws {
        let pair = try await makePair()
        let (session, movie) = (pair.session, pair.movie)
        session.setPausesWhenInactive(false, for: movie.id)
        #expect(!movie.isAutoPaused && movie.engine.state == .playing)
    }

    @Test func leavingMultiViewPlaysOnTheKeptTile() async throws {
        let pair = try await makePair()
        let (session, movie) = (pair.session, pair.movie)
        session.exitMultiView(keeping: movie.id)
        #expect(movie.engine.state == .playing)
    }

    @Test func aRestartedTilePausesAtItsFirstPictureAndANewItemStartsWithoutTheOption() async throws {
        let pair = try await makePair()
        let (session, movie) = (pair.session, pair.movie)
        shop.startState = .connecting
        session.restartEngines()
        let engine = try #require(shop.last("movie"))
        #expect(engine.state == .connecting && !movie.isAutoPaused)
        let waiting = try #require(movie.autoPauseTask)
        engine.state = .playing
        await waiting.value
        #expect(movie.isAutoPaused && engine.state == .paused)

        shop.startState = .playing
        session.replaceNow(movie.id, with: "other")
        #expect(!movie.pausesWhenInactive && movie.engine.state == .playing)
    }

    @Test func pictureInPicturesSnapshotKeepsTheOption() async throws {
        let pair = try await makePair()
        let session = pair.session
        let movie = pair.movie
        let live = pair.live
        let snapshot = try #require(session.snapshot())
        #expect(snapshot.pausingIndices == [0])
        session.exitMultiView(keeping: live.id)
        await session.restore(snapshot)
        await session.settleAudio()
        let restored = try #require(session.tiles.first)
        #expect(restored.id != movie.id && restored.pausesWhenInactive)
        #expect(restored.engine.state == .paused)
    }
}
