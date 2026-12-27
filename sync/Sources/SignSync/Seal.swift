import CryptoKit
import Foundation

public struct SyncError: LocalizedError, Equatable {
    public enum Reason: Sendable { case offline, unpaired, newer, damaged, declined, busy, expired, server }
    public let reason: Reason
    public var detail = ""

    public init(_ reason: Reason, _ detail: String = "") { (self.reason, self.detail) = (reason, detail) }

    public var errorDescription: String? {
        switch reason {
        case .offline: "The sync storage cannot be reached."
        case .unpaired: "This device is no longer paired."
        case .newer: "Update Sign on this device. The other one uses a newer version."
        case .damaged: "The synced data cannot be read."
        case .declined: "The Mac declined."
        case .busy: "Another device is pairing with this code. Create a new link on your Mac."
        case .expired: "This code no longer works. Create a new link on your Mac."
        case .server: "The sync storage reported a problem. \(detail)"
        }
    }
}

/// Every message is encrypted and signed with ChaCha20-Poly1305 before it leaves the device.
public enum Seal {
    /// A key for one purpose. `context` keeps keys for different purposes apart.
    static func key(_ secret: Data, _ context: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("sign-sync 1 \(context)".utf8), outputByteCount: 32)
    }

    static func close(_ data: Data, _ secret: Data, _ context: String, bound: Data = Data()) throws -> Data {
        let small = try (data as NSData).compressed(using: .zlib) as Data
        return try ChaChaPoly.seal(small, using: key(secret, context), authenticating: bound).combined
    }

    static func open(_ data: Data, _ secret: Data, _ context: String, bound: Data = Data()) throws -> Data {
        do {
            let small = try ChaChaPoly.open(.init(combined: data), using: key(secret, context), authenticating: bound)
            return try (small as NSData).decompressed(using: .zlib) as Data
        } catch { throw SyncError(.damaged) }
    }

    public static func random(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })  // SystemRandomNumberGenerator is secure
    }
}

public extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
