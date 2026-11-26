import Foundation

/// One Server-Sent Event (WHATWG HTML, "Server-sent events"): a message a server pushed down an open
/// `text/event-stream` response.
public nonisolated struct ServerSentEvent: Hashable, Sendable {
    /// The stream's last event ID when this was sent: what a reconnect sends as `Last-Event-ID`.
    public var id: String?
    /// The event's name; `message` unless the server named it.
    public var event: String
    /// The `data` lines, joined with newlines.
    public var data: String

    public init(id: String? = nil, event: String = "message", data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

/// Turns the bytes of an event stream into events, as the standard's parser does: lines end in CR, LF or CRLF,
/// `data` lines add up, a blank line sends the event, a line starting with `:` is a comment (a keep-alive), and
/// unknown fields are ignored.
///
/// Bounded: an event bigger than `maxEventBytes` is dropped (its `id` still counts, so a reconnect doesn't ask for it
/// again), and nothing is kept between events but the last event ID and the server's `retry` time.
public nonisolated struct ServerSentEventParser: Sendable {
    public static let defaultMaxEventBytes = 1 << 20

    /// The ID a reconnect sends, from the newest `id` field seen (also of an event still being read).
    public private(set) var lastEventID: String?
    /// The reconnection time the server asked for, when it sent one.
    public private(set) var retry: Duration?

    private let maxEventBytes: Int
    private var line: [UInt8] = []
    private var data: [UInt8] = []
    private var hasData = false
    private var eventName = ""
    private var isOverflowing = false
    private var skipsLineFeed = false
    private var isAtStart = true

    public init(maxEventBytes: Int = ServerSentEventParser.defaultMaxEventBytes) {
        self.maxEventBytes = max(maxEventBytes, 1)
    }

    /// Adds one byte of the stream; the event it completes, if it ends one.
    public mutating func consume(_ byte: UInt8) -> ServerSentEvent? {
        switch byte {
        case 0x0A where skipsLineFeed:
            skipsLineFeed = false
            return nil
        case 0x0A, 0x0D:
            skipsLineFeed = byte == 0x0D
            return endLine()
        default:
            skipsLineFeed = false
            if line.count + data.count < maxEventBytes {
                line.append(byte)
            } else {
                isOverflowing = true
            }
            return nil
        }
    }

    /// Adds a run of bytes; the events they complete.
    public mutating func consume(_ bytes: some Sequence<UInt8>) -> [ServerSentEvent] {
        var events: [ServerSentEvent] = []
        for byte in bytes {
            if let event = consume(byte) { events.append(event) }
        }
        return events
    }

    private mutating func endLine() -> ServerSentEvent? {
        defer { line.removeAll(keepingCapacity: true) }
        if isAtStart {
            isAtStart = false
            // A byte order mark before the first line isn't part of it.
            if line.starts(with: [0xEF, 0xBB, 0xBF]) { line.removeFirst(3) }
        }
        guard !line.isEmpty else { return dispatch() }
        guard line[0] != UInt8(ascii: ":") else { return nil }
        let colon = line.firstIndex(of: UInt8(ascii: ":")) ?? line.endIndex
        var value = line[min(colon + 1, line.endIndex)...]
        if value.first == UInt8(ascii: " ") { value = value.dropFirst() }
        switch String(bytes: line[..<colon], encoding: .utf8) {
        case "data":
            if hasData { data.append(0x0A) }
            data.append(contentsOf: value)
            hasData = true
        case "event":
            eventName = String(bytes: value, encoding: .utf8) ?? ""
        case "id":
            // An ID with a NUL in it is ignored.
            if !value.contains(0), let text = String(bytes: value, encoding: .utf8) { lastEventID = text }
        case "retry":
            if !value.isEmpty, value.allSatisfy({ (0x30...0x39).contains($0) }),
               let milliseconds = String(bytes: value, encoding: .utf8).flatMap(Int.init) {
                retry = .milliseconds(milliseconds)
            }
        default:
            break
        }
        return nil
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            data.removeAll(keepingCapacity: true)
            hasData = false
            eventName = ""
            isOverflowing = false
        }
        // Data that isn't UTF-8 is dropped with its event.
        guard hasData, !isOverflowing, let text = String(bytes: data, encoding: .utf8) else { return nil }
        return ServerSentEvent(id: lastEventID, event: eventName.isEmpty ? "message" : eventName, data: text)
    }
}

/// What an open event stream reports, in order.
public nonisolated enum ServerSentEventUpdate: Hashable, Sendable {
    /// The server answered and the stream is open.
    case open
    case event(ServerSentEvent)
    /// The server asked for this wait before a reconnect.
    case retry(Duration)
}

/// Opens event streams. Injected so tests run without the network.
public nonisolated protocol ServerSentEventConnecting: Sendable {
    /// Connects to `url` when the stream is first read, and reports until the server closes it (the stream
    /// finishes), the connection fails (it throws a `RemoteDocumentError`) or the reader stops (the connection is
    /// cancelled). `lastEventID` is sent as `Last-Event-ID`, so the server resumes after it.
    func updates(at url: URL, lastEventID: String?) -> AsyncThrowingStream<ServerSentEventUpdate, any Error>
}

/// How long to wait before reconnecting an event stream: the server's `retry` time (3 s without one), doubled after
/// every failure up to a cap, with jitter so many clients don't return together.
public nonisolated struct ReconnectBackoff: Sendable {
    public static let defaultBase: Duration = .seconds(3)

    public var base: Duration
    public var cap: Duration
    private(set) var failures = 0

    public init(base: Duration = ReconnectBackoff.defaultBase, cap: Duration = .seconds(60)) {
        self.base = base
        self.cap = cap
    }

    /// The stream opened: the next wait starts from the base again.
    public mutating func reset() {
        failures = 0
    }

    /// The wait before the next attempt: between half and all of `base × 2^failures`, at most `cap`.
    /// - Parameter jitter: 0...1; random by default.
    public mutating func next(jitter: Double = .random(in: 0...1)) -> Duration {
        let full = min(base * (1 << min(failures, 8)), cap)
        failures += 1
        return full * (0.5 + 0.5 * min(max(jitter, 0), 1))
    }
}
