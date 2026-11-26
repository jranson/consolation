import Foundation

/// Bullpen's event stream (`rel/events`, Server-Sent Events carrying CloudEvents): one connection while the host
/// follows it, resumed with `Last-Event-ID` after a drop, reconnected with jittered backoff. An event drops what the
/// source cached about its subject, publishes the Home shelves again, and is passed on to `changes()`. It only
/// reads, on the server's own origin, and never before something else has read the server.
extension BullpenSource {
    public func followEvents() async {
        guard let eventConnector, !eventState.isRunning else { return }
        eventState.isRunning = true
        defer {
            eventState.isRunning = false
            setFollowing(false)
        }
        while !Task.isCancelled {
            guard let url = await eventsURL() else { return }
            do {
                for try await update in eventConnector.updates(at: url, lastEventID: eventState.lastEventID) {
                    await handle(update)
                }
            } catch RemoteDocumentError.status(let code, _) {
                // Sign-in required (a signed-in source replaces this one), or no event stream after all.
                if [401, 403, 404].contains(code) { return }
                // An ID the server no longer knows: start from now, and read everything again.
                if code == 400 { eventState.lastEventID = nil }
            } catch {
                // Dropped or unreachable: try again.
            }
            setFollowing(false)
            try? await Task.sleep(for: eventState.backoff.next())
        }
    }

    public func changes() async -> AsyncStream<LibraryChange> {
        let (stream, continuation) = ChangeObservers.makeStream()
        let observerID = eventState.observers.add(continuation)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeChangeObserver(observerID) }
        }
        continuation.yield(.following(eventState.isFollowing))
        return stream
    }

    private func removeChangeObserver(_ observerID: UInt64) {
        eventState.observers.remove(observerID)
    }

    /// The event stream's URL once the catalog has been read (by Home, the Library pane or the player); nil when
    /// the server has none, needs a sign-in, or the follower was cancelled while waiting.
    private func eventsURL() async -> URL? {
        while catalog == nil {
            do {
                try await Task.sleep(for: eventState.catalogPoll)
            } catch {
                return nil
            }
        }
        guard let catalog, isOpen(catalog),
              let url = catalog.url(BullpenVocabulary.events), Self.isSameOrigin(url, client.baseURL)
        else { return nil }
        return url
    }

    private func handle(_ update: ServerSentEventUpdate) async {
        switch update {
        case .open:
            eventState.backoff.reset()
            // Reconnected without a place to resume from: whatever happened meanwhile was missed.
            if eventState.hasOpened, eventState.lastEventID == nil { forgetEverything() }
            eventState.hasOpened = true
            setFollowing(true)
        case .retry(let wait):
            eventState.backoff.base = min(max(wait, .milliseconds(500)), .seconds(60))
        case .event(let event):
            if let eventID = event.id, !eventID.isEmpty { eventState.lastEventID = eventID }
            guard let cloud = try? CloudEvent(json: Data(event.data.utf8)), let parsed = BullpenEvent(cloud)
            else { return }
            apply(parsed)
        }
    }

    private func apply(_ event: BullpenEvent) {
        switch event {
        case let .recording(subject, state, channel, from, until, problem):
            forgetChannels()
            // A scheduled recording is on no shelf yet.
            if state != .scheduled {
                feeds.removeAll()
                scheduleShelfRefresh()
            }
            guard let url = serverURL("api/v1/" + subject) else { return }
            let status = RecordingStatus(id: url.absoluteString, state: state, start: from, end: until)
            let item = channel.map { MediaItemID(source: id, key: Self.channelPrefix + $0) }
            emit(.recording(status, channel: item, problem: BullpenEvent.explanation(ofProblem: problem)))
        case .guide:
            forgetChannels()
            emit(.guide)
        case .library:
            feeds.removeAll()
            scheduleShelfRefresh()
            emit(.library)
        }
    }

    private func forgetEverything() {
        forgetChannels()
        feeds.removeAll()
        scheduleShelfRefresh()
        emit(.guide)
        emit(.library)
    }

    /// Publishes the shelves again shortly, once for a burst of events, when anything showed them before.
    private func scheduleShelfRefresh() {
        guard lastContributions != nil, eventState.shelfRefresh == nil else { return }
        eventState.shelfRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            await self?.runShelfRefresh()
        }
    }

    private func runShelfRefresh() async {
        eventState.shelfRefresh = nil
        await refreshShelves()
    }

    private func setFollowing(_ isFollowing: Bool) {
        guard eventState.isFollowing != isFollowing else { return }
        eventState.isFollowing = isFollowing
        emit(.following(isFollowing))
    }

    private func emit(_ change: LibraryChange) {
        eventState.observers.yield(change)
    }

    /// Tests: how often a waiting follower looks for the catalog.
    func setEventCatalogPoll(_ poll: Duration) {
        eventState.catalogPoll = poll
    }
}
