import CryptoKit
import Foundation
import Network

public struct CloudError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Account: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
}

/// Sign-in with Cloudflare in the browser (OAuth with PKCE), and what Sign does with it.
/// Sign uses the token once to set up the Worker and gives it back right after.
public struct Cloudflare: Sendable {
    /// The ID of the OAuth client. It is not in the source, the build takes it from mac/Local.xcconfig.
    public static var client: String { Bundle.main.object(forInfoDictionaryKey: "CloudflareClientID") as? String ?? "" }
    /// This exact address is registered for the client.
    static let port: UInt16 = 47823
    static let redirect = "http://127.0.0.1:47823/callback"
    static let scopes = "workers-scripts.admin account-settings.read"

    public let token: String
    var api = URL(string: "https://api.cloudflare.com/client/v4")!
    var session = URLSession.shared

    // MARK: Sign-in

    /// Opens the browser through `open` and waits until the user comes back.
    public static func signIn(client: String = Self.client, open: @escaping @Sendable (URL) async -> Void) async throws -> Cloudflare {
        guard !client.isEmpty else { throw CloudError("This build of Sign has no Cloudflare client ID. See docs/pairing.md.") }
        let verifier = random(), state = random()
        var url = URLComponents(string: "https://dash.cloudflare.com/oauth2/auth")!
        url.queryItems = [
            .init(name: "client_id", value: client), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirect), .init(name: "scope", value: scopes), .init(name: "state", value: state),
            .init(name: "code_challenge", value: base64(Data(SHA256.hash(data: Data(verifier.utf8))))),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        let page = url.url!
        let answer = try await Callback.wait(port: port, state: state) { await open(page) }
        if let error = answer["error"] {
            throw error == "access_denied" ? CancellationError() : CloudError("Cloudflare: \(answer["error_description"] ?? error)")
        }
        guard let code = answer["code"] else { throw CloudError("Cloudflare did not finish the sign-in.") }
        struct Reply: Decodable { let access_token: String }
        let data = try await form("token", ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                                            "client_id": client, "code_verifier": verifier])
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw CloudError("Cloudflare did not finish the sign-in.") }
        return Cloudflare(token: reply.access_token)
    }

    /// Gives the token back. After that Sign has no access to the account.
    public func signOut() async {
        _ = try? await Self.form("revoke", ["token": token, "client_id": Self.client])
    }

    private static func form(_ path: String, _ fields: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://dash.cloudflare.com/oauth2/" + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        request.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            struct Problem: Decodable { let error: String?; let error_description: String? }
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            throw CloudError("Cloudflare: \(problem?.error_description ?? problem?.error ?? "The sign-in failed.")")
        }
        return data
    }

    private static func random() -> String { base64(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }
    private static func base64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: Account

    public func accounts() async throws -> [Account] { try await call("GET", "accounts?per_page=50") ?? [] }

    /// Uploads the Worker, or replaces an older one with the same name. Returns its address.
    public func deploy(_ script: Data, name: String, admin: String, to account: Account) async throws -> URL {
        let root = "accounts/\(account.id)/workers/"
        let subdomain = try await subdomain(root)

        struct Script: Decodable { let id: String; let migration_tag: String? }
        let scripts: [Script] = try await call("GET", root + "scripts") ?? []
        var metadata: [String: Any] = [
            "main_module": "worker.js", "compatibility_date": "2026-09-01",
            "bindings": [["type": "durable_object_namespace", "name": "BOX", "class_name": "Box"],
                         ["type": "secret_text", "name": "ADMIN", "text": admin]],
        ]
        if scripts.first(where: { $0.id == name })?.migration_tag == nil {  // only the first time
            metadata["migrations"] = ["new_tag": "v1", "steps": [["new_sqlite_classes": ["Box"]]]]
        }
        let boundary = "sign-" + UUID().uuidString
        var body = Data()
        for (name, file, type, content) in [
            ("metadata", "", "application/json", try JSONSerialization.data(withJSONObject: metadata)),
            ("worker.js", "; filename=\"worker.js\"", "application/javascript+module", script),
        ] {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\(file)\r\nContent-Type: \(type)\r\n\r\n".utf8)
            body += content + Data("\r\n".utf8)
        }
        body += Data("--\(boundary)--\r\n".utf8)
        let _: Ignored? = try await call("PUT", root + "scripts/" + name, body, "multipart/form-data; boundary=" + boundary)
        let _: Ignored? = try await call("POST", root + "scripts/\(name)/subdomain", Data(#"{"enabled":true,"previews_enabled":false}"#.utf8))
        return URL(string: "https://\(name).\(subdomain).workers.dev")!
    }

    /// Deletes the Worker and everything in it.
    public func remove(name: String, from account: Account) async throws {
        do {
            let _: Ignored? = try await call("DELETE", "accounts/\(account.id)/workers/scripts/\(name)?force=true")
        } catch let error as APIError where error.status == 404 {}
    }

    /// The part of the address that all Workers of an account share. New accounts do not have one yet.
    private func subdomain(_ root: String) async throws -> String {
        struct Reply: Decodable { let subdomain: String? }
        do {
            let reply: Reply? = try await call("GET", root + "subdomain")
            if let name = reply?.subdomain, !name.isEmpty { return name }
        } catch let error as APIError where error.status == 404 {}
        let name = "sign-" + (0..<10).map { _ in String("abcdefghijkmnpqrstuvwxyz23456789".randomElement()!) }.joined()
        let reply: Reply? = try await call("PUT", root + "subdomain", JSONEncoder().encode(["subdomain": name]))
        return reply?.subdomain ?? name
    }

    // MARK: Requests

    struct APIError: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? { "Cloudflare: " + message }
    }
    private struct Ignored: Decodable { init(from decoder: Decoder) {} }
    private struct Envelope<T: Decodable>: Decodable { let result: T? }
    private struct Failure: Decodable {
        struct Item: Decodable { let code: Int; let message: String }
        let errors: [Item]?
    }

    private func call<T: Decodable>(_ method: String, _ path: String, _ body: Data? = nil, _ type: String = "application/json") async throws -> T? {
        var request = URLRequest(url: URL(string: api.absoluteString + "/" + path)!)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 60
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            throw APIError(status: status, message: failure?.errors?.first.map { "\($0.message) (\($0.code))" } ?? "Error \(status)")
        }
        return try JSONDecoder().decode(Envelope<T>.self, from: data).result
    }

    /// A new address needs a moment, above all in a new account.
    public static func waitUntilReady(_ server: URL, seconds: Double = 240) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        while Date() < deadline {
            if let (data, _) = try? await session.data(from: server), data.starts(with: Data("sign-sync".utf8)) { return }
            try await Task.sleep(nanoseconds: 3_000_000_000)
        }
        throw CloudError("The storage was set up, but does not answer yet. Try again in a few minutes.")
    }
}

/// Waits on this Mac for the browser to come back from the sign-in. Other devices cannot reach it.
private final class Callback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sign.callback")
    private let listener: NWListener
    private let state: String
    private var result: CheckedContinuation<[String: String], Error>?

    static func wait(port: UInt16, state: String, ready: @escaping @Sendable () async -> Void) async throws -> [String: String] {
        let callback = try Callback(port, state)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { callback.start($0, ready) }
        } onCancel: { callback.queue.async { callback.finish(.failure(CancellationError())) } }
    }

    private init(_ port: UInt16, _ state: String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        (listener, self.state) = (try NWListener(using: parameters), state)
    }

    private func start(_ result: CheckedContinuation<[String: String], Error>, _ ready: @escaping @Sendable () async -> Void) {
        queue.async { [self] in
            self.result = result
            listener.stateUpdateHandler = { [weak self] in
                switch $0 {
                case .ready: Task { await ready() }
                case .failed: self?.finish(.failure(CloudError("Another app uses the port Sign needs for the sign-in. Quit it and try again.")))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.receive($0) }
            listener.start(queue: queue)
        }
    }

    private func finish(_ value: Result<[String: String], Error>) {
        result?.resume(with: value)
        result = nil
        listener.cancel()
    }

    private func receive(_ connection: NWConnection, _ earlier: Data = Data()) {
        if earlier.isEmpty { connection.start(queue: queue) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isDone, error in
            guard let self, error == nil else { return connection.cancel() }
            let text = earlier + (data ?? Data())
            guard let end = text.range(of: Data("\r\n".utf8)) else {
                return isDone || text.count > 16384 ? connection.cancel() : receive(connection, text)
            }
            let line = String(decoding: text[..<end.lowerBound], as: UTF8.self).split(separator: " ")
            let url = line.count > 1 ? URLComponents(string: String(line[1])) : nil
            let answer = Dictionary((url?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
            // Only the page that belongs to this sign-in counts.
            let isOurs = url?.path == "/callback" && answer["state"] == state && (answer["code"] != nil || answer["error"] != nil)
            let words = !isOurs ? "Nothing to see here." : answer["code"] != nil ? "Go back to Sign." : "The sign-in was canceled. Go back to Sign."
            let page = """
            <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Sign</title>
            <style>:root{color-scheme:light dark}body{font:19px -apple-system,sans-serif;display:grid;place-items:center;height:90vh}</style>
            <p>\(words)</p><script>history.replaceState(null, "", "/")</script>
            """
            let head = "HTTP/1.1 \(isOurs ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + page).utf8), contentContext: .finalMessage, completion: .contentProcessed { _ in
                connection.cancel()
                if isOurs { self.finish(.success(answer)) }
            })
        }
    }
}
