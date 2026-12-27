import CryptoKit
import Foundation

/// The place in the Cloudflare account of the user where one iPhone and its Mac leave their data.
public struct Mailbox: Codable, Hashable, Sendable, Identifiable {
    public let server: URL
    public let id: String
    public let token: String
    public let key: Data

    /// The Mac makes everything from one secret. `admin` is what the Worker checks tokens with.
    public init(server: URL, id: String, secret: Data) {
        (self.server, self.id) = (server, id)
        token = Data(HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: SymmetricKey(data: Self.admin(secret)))).hex
        key = Seal.key(secret, "box " + id).withUnsafeBytes { Data($0) }
    }

    public static func admin(_ secret: Data) -> Data { Seal.key(secret, "admin").withUnsafeBytes { Data($0) } }
    public static func newID() -> String { Seal.random(16).hex }

    enum Content { case same, empty, document(Document) }
    struct Answer {
        let content: Content
        let version: String?
        let seen: Date?
    }

    func get(_ role: Role, version: String?) async throws -> Answer {
        let (data, response) = try await send("GET", role, version.map { ["If-None-Match": $0] } ?? [:])
        let tag = response.value(forHTTPHeaderField: "ETag")
        let seen = response.value(forHTTPHeaderField: "Sign-Seen").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        switch response.statusCode {
        case 200:
            let document = try Document(Seal.open(data, key, "document", bound: Data(id.utf8)))
            return Answer(content: .document(document), version: tag, seen: seen)
        case 204: return Answer(content: .empty, version: nil, seen: seen)
        case 304: return Answer(content: .same, version: version, seen: seen)
        default: throw problem(response)
        }
    }

    /// Returns the new version, or nil if another device was faster.
    func put(_ document: Document, _ role: Role, replacing version: String?) async throws -> String? {
        let body = try Seal.close(document.encoded(), key, "document", bound: Data(id.utf8))
        let (_, response) = try await send("PUT", role, ["If-Match": version ?? "none"], body)
        switch response.statusCode {
        case 200: return response.value(forHTTPHeaderField: "ETag")
        case 412: return nil
        default: throw problem(response)
        }
    }

    /// Deletes the content and closes the box. The other device learns that it is no longer paired.
    public func close(_ role: Role) async throws {
        let (_, response) = try await send("DELETE", role)
        guard [200, 410].contains(response.statusCode) else { throw problem(response) }
    }

    private func problem(_ response: HTTPURLResponse) -> SyncError {
        switch response.statusCode {
        case 410: SyncError(.unpaired)
        case 413: SyncError(.server, "There is too much to sync.")
        case 429: SyncError(.server, "The daily limit of the free Cloudflare plan is reached.")
        default: SyncError(.server, "(\(response.statusCode))")
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private func send(_ method: String, _ role: Role, _ headers: [String: String] = [:], _ body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: server.appendingPathComponent(id))
        request.httpMethod = method
        request.httpBody = body
        request.allHTTPHeaderFields = headers
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(role.rawValue, forHTTPHeaderField: "Sign-Role")
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw SyncError(.offline) }
            return (data, response)
        } catch is URLError {
            try Task.checkCancellation()
            throw SyncError(.offline)
        }
    }
}

public enum Role: String, Codable, Sendable { case mac, phone }
