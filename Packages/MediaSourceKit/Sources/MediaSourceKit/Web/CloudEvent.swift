import Foundation

/// A CloudEvents 1.0 event in structured JSON mode: the envelope a server wraps its own events in. The context
/// attributes are read here; `data` is left to the source that knows the event type.
public nonisolated struct CloudEvent: Hashable, Sendable {
    public var id: String
    /// Who sent it (`/dvr`), a URI reference.
    public var source: String
    /// What happened, a reverse-DNS name.
    public var type: String
    public var specVersion: String
    public var time: Date?
    /// What it is about, within the source (`recordings/42`).
    public var subject: String?
    public var dataContentType: String?
    /// `data` as bytes: JSON for a JSON value, the text of a string, or the decoded `data_base64`.
    public var data: Data?

    public static let mediaType = "application/cloudevents+json"

    public init(id: String, source: String, type: String, specVersion: String = "1.0", time: Date? = nil,
                subject: String? = nil, dataContentType: String? = nil, data: Data? = nil) {
        self.id = id
        self.source = source
        self.type = type
        self.specVersion = specVersion
        self.time = time
        self.subject = subject
        self.dataContentType = dataContentType
        self.data = data
    }

    /// Parses one event. It must be a JSON object with the required attributes (`specversion` 1.x, `id`, `source`,
    /// `type`); attributes this doesn't know are ignored.
    public init(json: Data) throws(RemoteDocumentError) {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let version = root["specversion"] as? String, version.hasPrefix("1."),
              let id = root["id"] as? String, !id.isEmpty,
              let source = root["source"] as? String, let type = root["type"] as? String, !type.isEmpty
        else { throw .malformed("not a CloudEvent") }
        self.id = id
        self.source = source
        self.type = type
        specVersion = version
        time = (root["time"] as? String).flatMap(OPDSDates.parse)
        subject = root["subject"] as? String
        dataContentType = root["datacontenttype"] as? String
        if let encoded = root["data_base64"] as? String {
            data = Data(base64Encoded: encoded)
        } else if let text = root["data"] as? String {
            data = Data(text.utf8)
        } else if let value = root["data"], JSONSerialization.isValidJSONObject(value) {
            data = try? JSONSerialization.data(withJSONObject: value)
        }
    }

    /// `data` decoded as JSON; nil when there is none or it isn't a `T`.
    public func decodedData<T: Decodable>(_ type: T.Type) -> T? {
        data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
