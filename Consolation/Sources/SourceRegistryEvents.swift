//
//  SourceRegistryEvents.swift
//  Consolation
//
//  Library servers' event streams (Bullpen's): one connection per server while the app is in front, so a recording
//  starting or ending, or a new library item, shows right away. Each source keeps its own place in the stream and
//  resumes there. A source connects only after something else has read its server, and only to the server the user
//  added; nothing here runs with no library server.
//

import Foundation
import MediaSourceKit

extension SourceRegistry {
    /// The app came to the front (follow every library server's events) or left it (close the connections).
    func setFollowsEvents(_ follows: Bool) {
        guard followsEvents != follows else { return }
        followsEvents = follows
        syncEventFollowers()
    }

    /// One follower per library source while events are followed; a removed or rebuilt source's follower ends.
    func syncEventFollowers() {
        let wanted = followsEvents ? librarySources : []
        let keys = Set(wanted.map { ObjectIdentifier($0) })
        for (key, task) in eventTasks where !keys.contains(key) {
            task.cancel()
            endingEventTasks[key] = task
            eventTasks[key] = nil
        }
        for source in wanted where eventTasks[ObjectIdentifier(source)] == nil {
            let key = ObjectIdentifier(source)
            // A source follows once: the follower that was just cancelled finishes first.
            let ending = endingEventTasks.removeValue(forKey: key)
            eventTasks[key] = Task { [weak self] in
                await ending?.value
                let listener = Task { [weak self] in
                    for await change in await source.changes() {
                        self?.libraryChanged(change, from: source.id)
                    }
                }
                // Returns at once for a server without events; otherwise when this follower is cancelled.
                await withTaskCancellationHandler {
                    await source.followEvents()
                } onCancel: {
                    listener.cancel()
                }
                listener.cancel()
            }
        }
    }

    private func libraryChanged(_ change: LibraryChange, from source: SourceID) {
        switch change {
        case .library:
            libraryRevisions[source, default: 0] += 1
        case .recording(let status, _, _) where !status.state.isActive:
            // A finished or removed recording changes the library's lists.
            libraryRevisions[source, default: 0] += 1
        default:
            break
        }
        onLibraryChange?(change, source)
    }
}

extension SourceRegistry {
    /// A Bullpen server as a source. Signed in, its requests and its event stream carry the sign-in's token, to the
    /// server's own origin only. Building it connects nowhere.
    static func bullpenSource(_ config: BullpenSourceConfig, at base: URL, signIn: OIDCSession.Saved?,
                              _ credentials: SourceCredentials) -> BullpenSource {
        let plain = RemoteDocumentFetcher(userAgent: userAgent)
        guard let signIn else {
            return BullpenSource(id: config.sourceID, name: config.name,
                                 client: BullpenClient(baseURL: base, fetcher: plain),
                                 events: ServerSentEventStream(userAgent: userAgent))
        }
        let session = OIDCSession(saved: signIn, store: credentials.store, source: config.sourceID,
                                  fetcher: RemoteDocumentFetcher(userAgent: userAgent))
        let fetcher = AuthorizedFetcher(base: plain, session: session, origin: base)
        let events = ServerSentEventStream(userAgent: userAgent) { await session.authorizationHeaders() }
        return BullpenSource(id: config.sourceID, name: config.name,
                             client: BullpenClient(baseURL: base, fetcher: fetcher), events: events,
                             authorization: session)
    }
}
