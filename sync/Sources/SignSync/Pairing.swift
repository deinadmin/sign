import CryptoKit
import Foundation

/// The link in the QR code: https://<host>/<token>/#1.<key>
public struct PairingLink: Hashable, Sendable {
    public let address: URL
    let key: Data

    public init?(_ text: String) {
        guard var parts = URLComponents(string: text), let host = parts.host, let fragment = parts.fragment,
              fragment.hasPrefix("1."), let key = Data(base64URL: String(fragment.dropFirst(2))), key.count == 32 else { return nil }
        #if DEBUG
        let isLocal = host == "127.0.0.1"
        #else
        let isLocal = false
        #endif
        guard !host.isEmpty, parts.scheme == "https" || isLocal else { return nil }
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        (address, self.key) = (url, key)
    }

    /// Reads sign://pair?link=<link>
    public init?(deepLink url: URL) {
        guard url.scheme == "sign", url.host == "pair",
              let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "link" })?.value
        else { return nil }
        self.init(link)
    }

    /// Six digits both devices show, so that the user sees they talk to each other.
    func code(_ hello: Data) -> String {
        let number = SHA256.hash(data: key + hello).prefix(4).reduce(0) { $0 << 8 | UInt32($1) } % 1_000_000
        let digits = String(format: "%06d", number)
        return digits.prefix(3) + " " + digits.suffix(3)
    }

    fileprivate func answerSecret(_ own: Curve25519.KeyAgreement.PrivateKey, _ other: Data) throws -> Data {
        let shared = try own.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: other))
        return key + shared.withUnsafeBytes { Data($0) }
    }
}

/// What the iPhone gets from the Mac.
public struct Invitation: Codable, Sendable {
    public let mac: String
    public let mailbox: Mailbox
    public init(mac: String, mailbox: Mailbox) { (self.mac, self.mailbox) = (mac, mailbox) }
}

/// The side of the iPhone.
public struct PairingRequest: Sendable {
    let link: PairingLink
    let own = Curve25519.KeyAgreement.PrivateKey()
    public let body: Data
    public var code: String { link.code(body) }

    /// `model` is the kind of device, like "iPhone18,1".
    public init(_ link: PairingLink, name: String, model: String? = nil) throws {
        self.link = link
        let guest = PairingGuest.Hello(name: name, model: model, publicKey: own.publicKey.rawRepresentation)
        body = try Seal.close(JSONEncoder().encode(guest), link.key, "hello")
    }

    /// Waits until someone confirms on the Mac.
    public func send() async throws -> Invitation {
        var request = URLRequest(url: link.address.appendingPathComponent("hello"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 40
        let deadline = Date(timeIntervalSinceNow: 300)
        var misses = 0
        while Date() < deadline {
            try Task.checkCancellation()
            guard let (data, response) = try? await URLSession.shared.data(for: request) else {
                try Task.checkCancellation()
                misses += 1
                if misses > 4 { throw SyncError(.expired) }
                try await Task.sleep(nanoseconds: 1_500_000_000)
                continue
            }
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return try open(data)
            case 202: misses = 0
            case 403: throw SyncError(.declined)
            case 409: throw SyncError(.busy)
            case 502, 503, 504:
                misses += 1
                if misses > 4 { throw SyncError(.expired) }
                try await Task.sleep(nanoseconds: 1_500_000_000)
            default: throw SyncError(.expired)
            }
        }
        throw SyncError(.expired)
    }

    func open(_ answer: Data) throws -> Invitation {
        guard answer.count > 32 else { throw SyncError(.damaged) }
        let secret = try link.answerSecret(own, answer.prefix(32))
        let data = try Seal.open(Data(answer.dropFirst(32)), secret, "answer", bound: Data(SHA256.hash(data: body)))
        return try JSONDecoder().decode(Invitation.self, from: data)
    }
}

/// The side of the Mac: a device that wants to pair.
public struct PairingGuest: Sendable {
    struct Hello: Codable { let name: String; let model: String?; let publicKey: Data }
    let link: PairingLink
    public let body: Data
    let hello: Hello
    public var code: String { link.code(body) }
    public var name: String { String(hello.name.filter { !$0.isNewline }.prefix(60)) }

    public var model: String? { hello.model }

    /// Nil if the sender does not know the key in the code.
    public init?(_ link: PairingLink, body: Data) {
        guard let data = try? Seal.open(body, link.key, "hello"), let hello = try? JSONDecoder().decode(Hello.self, from: data) else { return nil }
        (self.link, self.body, self.hello) = (link, body, hello)
    }

    public func answer(_ invitation: Invitation) throws -> Data {
        let own = Curve25519.KeyAgreement.PrivateKey()
        let secret = try link.answerSecret(own, hello.publicKey)
        let sealed = try Seal.close(JSONEncoder().encode(invitation), secret, "answer", bound: Data(SHA256.hash(data: body)))
        return own.publicKey.rawRepresentation + sealed
    }
}
