//
//  AppModel.swift
//  Consolation
//
//  Owns the app's long-lived models and injects them into the view hierarchy.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Observation
import PlaybackKit
import SwiftUI

@Observable
final class AppModel {
    /// Hidden sidebar items, for every window. Each window has its own `ShellModel` (`AppWindow`).
    let pillSettings = PillSettings()
    let preferences = PlaybackPreferences()
    let history = QuickPlayHistory()
    let sources = SourceStore()
    let favorites = AppFavorites()
    /// Resume positions of on-demand playback, for Continue Watching.
    let resumePositions = ResumeStore()
    let homeSettings = HomeSettings()
    /// Each library's Menu or Grid view.
    let libraryViews = LibraryViewPreferences()
    /// Explains Local Network access before the system's prompt (adding a tuner, a local Quick Play URL).
    let localNetwork = LocalNetworkGate()
    /// Where Home was (the Active Shelf and each shelf's card), restored in every window on the next launch.
    let homePositions = HomePositionStore()
    /// Tuner lineups, shared by the Live TV pane and Home's sources so neither doubles the other's requests.
    let lineups = LineupCache()
    let liveTV: LiveTVModel
    let session: PlayerSession
    /// YouTube links: YouTube's own embed in Now Playing (Mac, iPad, iPhone), or the YouTube app (Apple TV).
    let hostedVideos = HostedVideoPlayer()
    let nowPlayingInfo: NowPlayingInfoController
    /// The single owner of tuner connections; idle (no network) until a channel is played.
    let tunerBroker = TunerBroker(fetchStatus: TunerStatusReader.status(of:))
    /// Home's shelves: every source's contributions, local favorites and resume positions, in Settings › Home order.
    /// Idle until Home appears (`HomeModel.appear()`).
    let homeShelves: HomeShelfComposer
    /// The configured sources (MediaSourceKit) and their status. Builds them without connecting.
    let registry: SourceRegistry
    let home: HomeModel
    /// "Skip Commercials" during a library item's suspected ad breaks (Bullpen recordings).
    let adBreaks: AdBreakSkipper
    /// The player's Record menu, for a library server's live channels (Bullpen's DVR).
    let recordings: RecordingController
    /// The Live TV guide, from the library servers that have one and from the air. Idle until the Live TV pane shows.
    let guide: GuideModel
    /// The program the picture on screen belongs to (the banner and Now Playing).
    let playingProgram: PlayingProgram
    /// Logo Watch: muting by a logo's presence or absence (the player's More menu).
    let logoWatch: LogoWatchController
    /// The XMLTV guide the user gave an address for (Settings › Live TV).
    let xmltvGuide = XMLTVGuideStore()
    /// The guide broadcasters send over the air, read from any whole multiplex a tuner delivers.
    let broadcastGuide = BroadcastGuideCollector()
    /// Keeps what was read over the air across launches, and the sweeper that visits station groups for it.
    let broadcastKeeper: BroadcastGuideKeeper
    /// When to visit them: while the app is open and nothing plays.
    let guideSweeps: GuideSweepScheduler
    /// Signing in to a library server that asks for it (Settings › Library Servers).
    let signIn = ServerSignIn()
    /// The one owner of game-controller handlers (iPhone, iPad, Mac). Attaches nothing until `start()`.
    let controllers = GameControllers()
    #if !os(tvOS)
    /// The capture card viewer's session (Mac and iPad show it in the Capture Card pane).
    let capture = CaptureSessionManager()
    #endif

    init() {
        // Time-shift files of a run that was killed mid-stream.
        TransportStreamEngine.removeLeftoverTimeShiftFiles()
        liveTV = LiveTVModel(sources: sources, favorites: favorites, lineups: lineups, broker: tunerBroker)
        homeShelves = HomeShelfComposer(configuration: homeSettings.configuration,
                                        snapshotStore: FileHomeSnapshotStore(fileURL: Self.homeSnapshotURL))
        registry = SourceRegistry(store: sources, history: history, lineups: lineups, broker: tunerBroker,
                                  composer: homeShelves, favorites: favorites, resumePositions: resumePositions)
        adBreaks = AdBreakSkipper { [registry] id in await registry.adBreaks(for: id) }
        recordings = RecordingController(recorder: .app(registry))
        guide = GuideModel(provider: .app(registry, xmltv: xmltvGuide, broadcast: broadcastGuide))
        broadcastKeeper = BroadcastGuideKeeper(collector: broadcastGuide,
                                               sweeper: BroadcastGuideSweeper(broker: tunerBroker))
        xmltvGuide.lineup = { [liveTV] in liveTV.channels.lineupForGuide }
        registry.onLibraryChange = { [recordings, guide] change, source in
            recordings.changed(change, from: source)
            guide.changed(change)
        }
        home = HomeModel(composer: homeShelves, registry: registry, favorites: favorites,
                         resumePositions: resumePositions, settings: homeSettings)
        let factory = EngineFactory(preferences: preferences, broker: tunerBroker)
        session = PlayerSession(preferences: preferences,
                                capacity: TunerTileCapacity(broker: tunerBroker)) { item, tile, isAdded in
            factory.makeEngine(for: item, tile: tile, isAdded: isAdded)
        }
        session.streamKinds = factory.streamKinds
        registry.streamKinds = factory.streamKinds
        session.resumeRecorder = ResumeRecorder(store: resumePositions, history: history)
        session.hostedVideos = hostedVideos
        hostedVideos.stopsEngines = { [session] in session.stop() }
        hostedVideos.recordsHistory = { [history] url in history.record(url) }
        guideSweeps = GuideSweepScheduler(preferences: preferences, session: session, liveTV: liveTV, guide: guide,
                                          keeper: broadcastKeeper,
                                          needsGuideFirst: { [registry, xmltvGuide] in
                                              registry.hasLibrarySource || xmltvGuide.url != nil
                                          }, hasTuners: { [sources] in !sources.hdHomeRuns.isEmpty })
        logoWatch = LogoWatchController(session: session)
        logoWatch.start()
        playingProgram = PlayingProgram(session: session, guide: guide, recordings: recordings)
        session.programTitle = { [playingProgram] item in playingProgram.title(for: item) }
        nowPlayingInfo = NowPlayingInfoController(session: session)
        playingProgram.onChange = { [nowPlayingInfo] in nowPlayingInfo.update() }
        playingProgram.start()
        listenForBroadcastGuide()
        guideSweeps.start()
        pillSettings.readContent = { [sources, session, hostedVideos] in
            ShellContent(tunerCount: sources.hdHomeRuns.count + Self.standInTuners,
                         libraryCount: sources.bullpens.count + sources.plexServers.count,
                         isPlaying: session.isActive || hostedVideos.isActive,
                         libraries: sources.bullpens.map { SidebarLibrary(id: $0.sourceID, name: $0.name) }
                            + sources.plexServers.map { SidebarLibrary(id: $0.sourceID, name: $0.name) })
        }
    }

    /// Any whole multiplex the broker opens (shared multi-view tiles, a guide sweep) is also read for its guide. It
    /// costs no tuner and sends nothing. What an earlier launch read comes back first.
    private func listenForBroadcastGuide() {
        let collector = broadcastGuide
        let broker = tunerBroker
        let guide = guide
        let keeper = broadcastKeeper
        Task {
            await collector.setOnChange {
                Task { @MainActor in
                    guide.dataChanged()
                    keeper.changed()
                }
            }
            await keeper.restore()
            await broker.setMultiplexObserver { route, bytes in
                Task { await collector.collect(from: bytes, lineupSource: route.channel.source) }
            }
        }
    }

    /// Debug UI tests' stand-in guide (`-ConsolationTestGuide YES`) counts as a tuner, so Live TV is in the menu.
    private static var standInTuners: Int {
        #if DEBUG
        GuideModel.usesStandIn ? 1 : 0
        #else
        0
        #endif
    }

    /// Settings › Multi-view's tuner rules, for the broker (at launch and whenever they change).
    func applyTunerSettings() {
        let reserve = preferences.tunerReserve
        let policy: MultiplexPolicy = switch preferences.multiplexSharing {
        case .never: .never
        case .whenTunersAreShort: .whenTunersAreShort
        case .always: .always
        }
        let broker = tunerBroker
        Task {
            await broker.setReserve(reserve)
            await broker.setMultiplexPolicy(policy)
        }
    }

    /// Caches/<bundle ID>/home-snapshot.json: Home renders from it at launch. The system may purge it.
    static var homeSnapshotURL: URL {
        URL.cachesDirectory.appending(path: AppIdentifier.bundleID, directoryHint: .isDirectory)
            .appending(path: "home-snapshot.json", directoryHint: .notDirectory)
    }
}

extension View {
    /// Injects every app model into the environment.
    func appEnvironment(_ app: AppModel) -> some View {
        environment(app.pillSettings)
            .environment(app.preferences)
            .environment(app.history)
            .environment(app.sources)
            .environment(app.favorites)
            .environment(app.liveTV)
            .environment(app.session)
            .environment(app.adBreaks)
            .environment(app.recordings)
            .environment(app.guide)
            .environment(app.playingProgram)
            .environment(app.logoWatch)
            .environment(app.xmltvGuide)
            .environment(app.hostedVideos)
            .environment(app.registry)
            .environment(app.localNetwork)
            .environment(app.home)
            .environment(app.homeSettings)
            .environment(app.libraryViews)
            .environment(app.resumePositions)
            .environment(app.controllers)
            .environment(app.signIn)
            .captureEnvironment(app)
    }

    @ViewBuilder
    fileprivate func captureEnvironment(_ app: AppModel) -> some View {
        #if os(tvOS)
        self
        #else
        environment(app.capture)
        #endif
    }
}

/// Reads a tuner's `status.json` for the broker's free-tuner checks. Runs only while a channel is being tuned.
nonisolated enum TunerStatusReader {
    static func status(of ref: DeviceChannelRef) async throws(HDHomeRunClientError) -> [TunerStatus] {
        guard let host = ref.url.host() else { throw .invalidHost(ref.url.absoluteString) }
        return try await HDHomeRunClient(host: host).status()
    }
}
