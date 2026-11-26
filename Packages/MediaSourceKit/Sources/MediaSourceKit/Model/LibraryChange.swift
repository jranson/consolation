import Foundation

/// Something a library server said changed, over its event stream (`LibraryServerSource.changes()`). The source has
/// already dropped what it cached about it, so reading again asks the server.
public nonisolated enum LibraryChange: Hashable, Sendable {
    /// The event stream connected or dropped. While it is connected, changes arrive without asking.
    case following(Bool)
    /// A recording was scheduled, started, ended, failed, or was cancelled or deleted. `channel` is the live channel
    /// it records, when the source lists it; `problem` says why one failed or came out partial.
    case recording(RecordingStatus, channel: MediaItemID?, problem: String?)
    /// The guide or a series rule changed: what is on, and what is set to record, may differ.
    case guide
    /// The library changed (a new item, new artwork): feeds read before are stale.
    case library
}

/// The open `changes()` streams of one source actor.
nonisolated struct ChangeObservers {
    typealias Continuation = AsyncStream<LibraryChange>.Continuation

    private var continuations: [UInt64: Continuation] = [:]
    private var nextID: UInt64 = 0

    static func makeStream() -> (stream: AsyncStream<LibraryChange>, continuation: Continuation) {
        AsyncStream.makeStream(of: LibraryChange.self, bufferingPolicy: .bufferingNewest(64))
    }

    mutating func add(_ continuation: Continuation) -> UInt64 {
        defer { nextID &+= 1 }
        continuations[nextID] = continuation
        return nextID
    }

    mutating func remove(_ observerID: UInt64) {
        continuations[observerID] = nil
    }

    func yield(_ change: LibraryChange) {
        for continuation in continuations.values { continuation.yield(change) }
    }
}
