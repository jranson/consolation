import Foundation

/// A Bullpen server as a `MediaSource`: its live channels through Bullpen's proxy, and its OPDS library
/// (recordings, series, movies, TV).
///
/// - Top level: "Live TV" (`live:`) when the catalog offers channels, then the library root's navigation feeds
///   (`feed:<path>`). Feeds list their navigation as folders and their publications (`pub:<identifier>`) as items,
///   following `next` pages as far as a page request reaches.
/// - Live channels are `ch:<identifier>` (`ch:bullpen:ch/antenna-9-1`) and play the proxy's HLS stream. Recordings
///   play their acquisition link; one still being written grows and starts at its beginning.
/// - Bookmarks: a publication whose only video is a link to a hosting service (a YouTube video) plays as a
///   `.hostedVideo` descriptor, which the host shows in that service's embedded player. A bookmark to any other URL
///   (an acquisition link with no type) plays as `.http` of unknown container, which the host names from its bytes.
/// - Ad breaks: a recording's suspected commercial breaks come from its recording resource, read when it plays.
/// - Recording (`BullpenSourceRecording.swift`): the player's Record menu, only on a user action, is the one thing
///   it changes on the server. Otherwise read-only. It connects only to the server's own origin: artwork on other
///   hosts is left out, so cards draw their own faces.
/// - Sign-in (`BullpenSourceSignIn.swift`): a server whose catalog names an `oidc-issuer` reports `authRequired`
///   until the host gives it a sign-in at that issuer; its token goes only to the server's own origin.
/// - Guide (`BullpenSourceGuide.swift`): the server's schedule for its channels, read when the host asks.
/// - Events (`BullpenSourceEvents.swift`): while the host follows them, a recording starting or ending, a new library
///   item or a guide refresh drops what was cached and publishes the shelves again.
/// - No network until a method that needs the server is called (`id`, `kind`, `status()` never connect).
public actor BullpenSource: LibraryServerSource {
    public nonisolated let id: SourceID
    public nonisolated let kind = SourceKind.bullpen
    public nonisolated let name: String

    static let liveKey = "live:"
    static let channelPrefix = "ch:"
    /// How long a fetched feed or channel list is reused before it's read again.
    static let maxAge: Duration = .seconds(60)
    /// The most pages one request follows.
    static let maxPages = 20

    let client: BullpenClient
    private(set) var catalog: APICatalog?
    private var currentStatus = SourceStatus.ready
    var feeds: [String: CachedFeed] = [:]
    private var channelCache: (channels: [BullpenChannel], readAt: ContinuousClock.Instant)?
    /// Every publication seen, by key, with the feed URL its links resolve against.
    private var publications: [String: (publication: OPDSPublication, base: URL)] = [:]
    /// The time the airing on now is picked by; tests fix it.
    var now: @Sendable () -> Date = { .now }
    var observers = ContributionObservers()
    var lastContributions: [ShelfContribution]?
    var shelfTask: Task<Void, Never>?
    /// The event stream (`BullpenSourceEvents.swift`); nil for a source that never follows events.
    let eventConnector: (any ServerSentEventConnecting)?
    /// The user's sign-in, for a server that asks for one; nil for an open server, or before signing in.
    let authorization: OIDCSession?
    /// How the server's media links authenticate (`auth.media`), read once when signed in.
    var mediaAuth: String?
    var eventState = BullpenEventState()
    /// The guide window read last (`BullpenSourceGuide.swift`).
    var guideCache: CachedGuide?

    /// One feed's pages read so far, in order.
    struct CachedFeed {
        var title: String
        var folders: [MediaItem]
        var items: [MediaItem]
        var next: URL?
        var readAt: ContinuousClock.Instant
    }

    /// - Parameters:
    ///   - client: for a signed-in source, its fetcher adds the token (`AuthorizedFetcher`).
    ///   - authorization: the sign-in, when the user has one for this server.
    public init(id: SourceID, name: String, client: BullpenClient,
                events: (any ServerSentEventConnecting)? = nil, authorization: OIDCSession? = nil) {
        self.id = id
        self.name = name
        self.client = client
        eventConnector = events
        self.authorization = authorization
    }

    /// What a Bullpen server offers until its catalog is read (Home picks its placeholders from this before the
    /// server answers); afterwards, what the catalog lists. Not `liveTV` yet: its channels play from the Library
    /// pane but don't feed the Favorites and Live TV Channels shelves or the Live TV pane.
    static let expectedCapabilities: SourceCapabilities = [
        .browse, .recordings, .inProgressRecordings, .serverArtwork, .directPlay
    ]

    public func capabilities() -> SourceCapabilities {
        guard let catalog else { return Self.expectedCapabilities }
        var capabilities: SourceCapabilities = [.directPlay]
        if catalog.has(BullpenVocabulary.library) { capabilities.formUnion([.browse, .recordings, .serverArtwork]) }
        if catalog.has(BullpenVocabulary.recordings) { capabilities.insert(.inProgressRecordings) }
        if catalog.has(BullpenVocabulary.oidcIssuer) { capabilities.insert(.requiresAuth) }
        return capabilities
    }

    public func status() -> SourceStatus {
        currentStatus
    }

    // MARK: - Browsing

    public func children(of parent: MediaItemID?, page: PageRequest) async throws -> Page<MediaItem> {
        guard let parent else { return Page(slicing: try await topLevel(), with: page) }
        guard parent.source == id else { throw MediaSourceError.wrongSource(parent) }
        if parent.key == Self.liveKey {
            return Page(slicing: try await channels().map(channelItem), with: page)
        }
        // A video or a channel has no children.
        guard parent.key.hasPrefix(OPDSItems.feedPrefix) else { return Page(items: [], total: 0) }
        let feedURL = try client.resolve(String(parent.key.dropFirst(OPDSItems.feedPrefix.count).drop { $0 == "/" }))
        let feed = try await feed(at: feedURL, reaching: page.offset.addingReportingOverflow(page.limit).partialValue)
        return Self.page(feed.folders + feed.items, with: page, serverHasMore: feed.next != nil)
    }

    /// The window `request` asks for of the entries read so far. While the server has pages not read yet (the
    /// window reached the last entry read, or one request's page cap stopped short of it), the window has a next
    /// page and the total isn't known, so a pager keeps asking.
    static func page(_ read: [MediaItem], with request: PageRequest, serverHasMore: Bool) -> Page<MediaItem> {
        var page = Page(slicing: read, with: request)
        guard serverHasMore else { return page }
        page.total = nil
        let end = min(request.offset, read.count) + page.items.count
        if page.next == nil, !page.items.isEmpty, request.limit > 0 {
            page.next = PageRequest(offset: end, limit: request.limit)
        }
        return page
    }

    public func item(_ itemID: MediaItemID) async throws -> MediaItem {
        guard itemID.source == id else { throw MediaSourceError.wrongSource(itemID) }
        if let cached = publications[itemID.key] {
            if let item = publicationItem(cached.publication, base: cached.base) { return item }
        }
        if itemID.key.hasPrefix(Self.channelPrefix),
           let channel = try await channels().first(where: { channelKey($0) == itemID.key }) {
            return channelItem(channel)
        }
        throw MediaSourceError.notFound(itemID)
    }

    public func playback(for itemID: MediaItemID, request: PlaybackRequest) async throws -> PlaybackDescriptor {
        guard itemID.source == id else { throw MediaSourceError.wrongSource(itemID) }
        if itemID.key.hasPrefix(Self.channelPrefix) {
            guard let channel = try await channels().first(where: { channelKey($0) == itemID.key }),
                  let link = channel.streamLink(), let url = try? client.resolve(link.href) else {
                throw MediaSourceError.notFound(itemID)
            }
            return await authorized(Self.liveDescriptor(url: url, type: link.type))
        }
        guard let (publication, base) = try await publication(for: itemID) else {
            throw MediaSourceError.notFound(itemID)
        }
        guard let choice = OPDSPlayback.choice(for: publication, base: base) else {
            // A bookmark to a hosted video (YouTube) plays in the service's own embed, which the host shows.
            if let hosted = OPDSPlayback.hostedVideo(for: publication, base: base) {
                return OPDSPlayback.descriptor(for: hosted)
            }
            throw MediaSourceError.notPlayable(itemID)
        }
        var descriptor = OPDSPlayback.descriptor(for: choice, metadata: publication.metadata)
        if let start = request.start { descriptor.start = start }
        return await authorized(descriptor)
    }

    /// A recording's ad breaks, from its recording resource: the publication's `rel/recording` link, or for a
    /// recording without one, `api/v1/recordings/<id>` by its `urn:uuid:` identifier. Only on the server's own
    /// origin; nothing for anything that isn't a recording.
    public func adBreaks(for itemID: MediaItemID) async throws -> AdBreakList {
        guard itemID.source == id else { throw MediaSourceError.wrongSource(itemID) }
        guard let (publication, base) = try await publication(for: itemID),
              let url = recordingURL(publication, base: base), Self.isSameOrigin(url, client.baseURL)
        else { return .none }
        return try await tracking { try await client.recording(at: url) }.adBreaks ?? .none
    }

    func recordingURL(_ publication: OPDSPublication, base: URL) -> URL? {
        if let link = publication.link(BullpenVocabulary.recording) { return link.url(relativeTo: base) }
        let metadata = publication.metadata
        guard metadata.recordedAt != nil || metadata.inProgress, let identifier = metadata.identifier,
              identifier.hasPrefix(Self.uuidPrefix) else { return nil }
        return try? client.resolve("api/v1/recordings/" + identifier.dropFirst(Self.uuidPrefix.count))
    }

    static let uuidPrefix = "urn:uuid:"

    static func liveDescriptor(url: URL, type: String?) -> PlaybackDescriptor {
        let container = OPDSPlayback.container(for: OPDSLink(href: url.absoluteString, type: type).mediaType)
        let transport: PlaybackDescriptor.Transport = switch container {
        case .hls: .hls(url, headers: [:])
        case .dash: .dash(url)
        default: .http(url, headers: [:])
        }
        return PlaybackDescriptor(transport: transport, container: container ?? .unknown, isLive: true,
                                  start: .liveEdge)
    }

    // MARK: - Reading the server

    /// The catalog, read once per source; a failure is remembered in the status and thrown.
    func currentCatalog() async throws -> APICatalog {
        if let catalog { return catalog }
        do {
            let read = try await client.catalog()
            catalog = read
            currentStatus = isOpen(read) ? .ready : .authRequired
            return read
        } catch {
            currentStatus = Self.status(for: error)
            throw error
        }
    }

    private func topLevel() async throws -> [MediaItem] {
        let catalog = try await currentCatalog()
        try requireOpen(catalog)
        var items: [MediaItem] = []
        if catalog.has(BullpenVocabulary.channels) {
            items.append(MediaItem(id: MediaItemID(source: id, key: Self.liveKey), kind: .folder, title: "Live TV"))
        }
        if let root = catalog.url(BullpenVocabulary.library) {
            items += try await feed(at: root, reaching: 0).folders
        }
        return items
    }

    func channels() async throws -> [BullpenChannel] {
        if let channelCache, ContinuousClock.now - channelCache.readAt < Self.maxAge { return channelCache.channels }
        let catalog = try await currentCatalog()
        try requireOpen(catalog)
        guard let url = catalog.url(BullpenVocabulary.channels) else { return [] }
        let channels = try await tracking { try await client.channels(at: url) }.filter { !$0.isHidden }
        channelCache = (channels, .now)
        return channels
    }

    /// Tests: the time the airing on now is picked by.
    func setClock(_ clock: @escaping @Sendable () -> Date) {
        now = clock
    }

    /// The next read of the channels asks the server again (after a recording changed what they say).
    func forgetChannels() {
        channelCache = nil
    }

    /// The feed at `url` with at least `count` entries read (or all of them), reusing pages read recently.
    func feed(at url: URL, reaching count: Int) async throws -> CachedFeed {
        let key = OPDSItems.key(forFeed: url)
        var cached: CachedFeed
        if let existing = feeds[key], ContinuousClock.now - existing.readAt < Self.maxAge {
            cached = existing
        } else {
            let first = try await tracking { try await client.feed(at: url) }
            cached = CachedFeed(title: first.title, folders: [], items: [], next: nil, readAt: .now)
            absorb(first, from: url, into: &cached)
        }
        var pages = 1
        while cached.folders.count + cached.items.count < count, let next = cached.next, pages < Self.maxPages {
            absorb(try await tracking { try await client.feed(at: next) }, from: next, into: &cached)
            pages += 1
        }
        feeds[key] = cached
        return cached
    }

    private func absorb(_ feed: OPDSFeed, from url: URL, into cached: inout CachedFeed) {
        cached.folders += feed.navigation.compactMap { OPDSItems.folder(for: $0, source: id, base: url) }
        cached.items += remember(feed.publications, base: url)
        cached.next = feed.next?.url(relativeTo: url)
    }

    /// Items for publications, remembered so they can be played and looked up later.
    func remember(_ list: [OPDSPublication], base: URL) -> [MediaItem] {
        list.compactMap { publication in
            guard let item = publicationItem(publication, base: base) else { return nil }
            publications[item.id.key] = (publication, base)
            return item
        }
    }

    private func publication(for itemID: MediaItemID) async throws -> (OPDSPublication, URL)? {
        if let cached = publications[itemID.key] { return cached }
        // Not seen since launch (a card from Home's snapshot): the shelves' feeds are read again to find it.
        await refreshShelves()
        return publications[itemID.key].map { ($0.publication, $0.base) }
    }

    private func publicationItem(_ publication: OPDSPublication, base: URL) -> MediaItem? {
        let origin = client.baseURL
        return OPDSItems.item(for: publication, source: id, base: base) { Self.isSameOrigin($0, origin) }
    }

    func channelKey(_ channel: BullpenChannel) -> String {
        Self.channelPrefix + channel.identifier
    }

    private func channelItem(_ channel: BullpenChannel) -> MediaItem {
        let callSign = channel.callSign ?? channel.name ?? channel.number
        return MediaItem(id: MediaItemID(source: id, key: channelKey(channel)),
                         kind: .channel(number: channel.number, callSign: callSign, isHD: false, isFavorite: false),
                         title: channel.name ?? callSign, subtitle: channel.number, guide: channel.guide)
    }

    private func requireOpen(_ catalog: APICatalog) throws {
        if !isOpen(catalog) { throw RemoteDocumentError.status(401, nil) }
    }

    /// Runs a request, keeping the status current.
    private func tracking<T>(_ request: () async throws -> T) async throws -> T {
        do {
            let value = try await request()
            if currentStatus != .authRequired { currentStatus = .ready }
            return value
        } catch {
            currentStatus = Self.status(for: error)
            throw error
        }
    }

    static func status(for error: any Error) -> SourceStatus {
        switch error as? RemoteDocumentError {
        case .status(401, _), .status(403, _): .authRequired
        case .status(let code, let problem): .unreachable(problem?.message ?? "The server answered HTTP \(code).")
        case .unreachable(let message): .unreachable(message)
        case .tooLarge, .malformed: .degraded("The server sent something unexpected.")
        case nil: .unreachable(error.localizedDescription)
        }
    }

    static func isSameOrigin(_ url: URL, _ origin: URL) -> Bool {
        url.scheme?.lowercased() == origin.scheme?.lowercased()
            && url.host()?.lowercased() == origin.host()?.lowercased() && url.port == origin.port
    }
}
