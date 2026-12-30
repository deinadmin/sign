import CryptoKit
import Foundation

/// Something both devices should have.
public enum Item: Codable, Hashable, Sendable {
    case source(Source)
    case certificate(Certificate)

    public struct Source: Codable, Hashable, Sendable {
        public let url: URL
        public var name: String?
        public var identifier: String?
        public var icon: URL?
        public init(url: URL, name: String?, identifier: String?, icon: URL?) {
            (self.url, self.name, self.identifier, self.icon) = (url, name, identifier, icon)
        }
    }

    public struct Certificate: Codable, Hashable, Sendable {
        public var name: String?
        public let p12: Data
        public let profile: Data
        public let password: String
        public init(name: String?, p12: Data, profile: Data, password: String) {
            (self.name, self.p12, self.profile, self.password) = (name, p12, profile, password)
        }
    }

    public enum Kind: String, CaseIterable, Sendable { case source, certificate }
    public var kind: Kind { if case .source = self { .source } else { .certificate } }

    /// The same on every device. For certificates it matches `identity_id` in signcli/bridge.py.
    public var id: String {
        switch self {
        case .source(let source): "source:" + source.url.absoluteString
        case .certificate(let certificate): "certificate:" + Self.name(certificate.p12) + "-" + Self.name(certificate.profile)
        }
    }

    public static func kind(of id: String) -> Kind? { id.split(separator: ":").first.flatMap { Kind(rawValue: String($0)) } }
    /// The ID without its kind.
    public static func key(of id: String) -> String { String(id.drop { $0 != ":" }.dropFirst()) }
    private static func name(_ data: Data) -> String { String(Data(SHA256.hash(data: data)).hex.prefix(16)) }

    /// Tells whether the user changed something. Name and icon of a source come from the source itself, so they do not count.
    var digest: String {
        switch self {
        case .source: ""
        case .certificate(let certificate): Data(SHA256.hash(data: Data("\(certificate.name ?? "")\n\(certificate.password)".utf8))).hex
        }
    }
}

/// When something changed, and on which device. The later one wins.
struct Stamp: Codable, Hashable, Comparable {
    let time: Int64
    let device: String
    var deleted = false
    static func < (a: Stamp, b: Stamp) -> Bool { (a.time, a.device) < (b.time, b.device) }
}

/// The content of a mailbox.
struct Document: Codable {
    struct Entry: Codable {
        let stamp: Stamp
        let item: Item?
    }
    private struct Head: Decodable { let format: Int }
    static let format = 1

    var format = Self.format
    var entries: [String: Entry] = [:]
    /// The UDID of the iPhone this box belongs to, from the Mac. Apps cannot read their own.
    var udid: String?
    /// The apps on this iPhone. Only the iPhone writes it, and only the Mac writes `sighting`, so nothing has to be merged.
    var installed: [Installation]?
    /// What the Mac found on it.
    var sighting: Sighting?
    /// Lets Sign on this iPhone install apps like a computer. From the Mac, and only for this iPhone.
    var pairingFile: Data?

    init() {}

    init(_ data: Data) throws {
        guard let head = try? JSONDecoder().decode(Head.self, from: data) else { throw SyncError(.damaged) }
        guard head.format <= Self.format else { throw SyncError(.newer) }
        do { self = try JSONDecoder().decode(Self.self, from: data) } catch { throw SyncError(.damaged) }
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }
    var stamps: [String: Stamp] { entries.mapValues(\.stamp) }

    mutating func merge(_ other: Document) {
        entries.merge(other.entries) { $0.stamp < $1.stamp ? $1 : $0 }
    }
}
