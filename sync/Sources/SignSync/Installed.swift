import CryptoKit
import Foundation

/// What Sign writes into the Info.plist of the apps it signs, to find updates for them later.
/// `signcli/ipa.py` uses the same names.
public struct AppMark: Codable, Hashable, Sendable {
    public static let key = "SignMark"

    /// The bundle ID before Sign changed it.
    public var id: String?
    /// The name and the version in the store. They can differ from those in the app.
    public var name: String?
    public var version: String?
    /// The source the app comes from, as `URL.sourceID`. The address itself could contain a personal key, and signed apps get shared.
    public var source: String?
    /// The team of the certificate. iOS only replaces an app with one from the same team.
    public var team: String?
    /// The number of the URL scheme that tells whether the app is still installed.
    public var slot: Int?

    public init(id: String? = nil, name: String? = nil, version: String? = nil, source: String? = nil, team: String? = nil, slot: Int? = nil) {
        (self.id, self.name, self.version, self.source, self.team, self.slot) = (id, name, version, source, team, slot)
    }
}

/// An app that is installed on an iPhone.
public struct Installation: Codable, Hashable, Sendable, Identifiable {
    /// The bundle ID it is installed with.
    public let id: String
    public var name: String
    public var version: String
    /// When it was installed, or when it was first seen.
    public var date: Date
    public var mark: AppMark
    /// The source the user chose for updates. Empty for none, nil for the one it comes from.
    public var choice: String?

    public init(id: String, name: String, version: String, date: Date, mark: AppMark = .init(), choice: String? = nil) {
        (self.id, self.name, self.version, self.date, self.mark, self.choice) = (id, name, version, date, mark, choice)
    }
}

/// What the Mac found on an iPhone.
public struct Sighting: Codable, Hashable, Sendable {
    public let date: Date
    public let apps: [Installation]
    /// Apps the iPhone still lists, but that are no longer there.
    public let gone: [String]

    public init(date: Date, apps: [Installation], gone: [String]) { (self.date, self.apps, self.gone) = (date, apps, gone) }

    /// Compares what the Mac found with the list of the iPhone. `present` are the IDs of all apps, `apps` those worth showing.
    public init(date: Date, apps: [Installation], present: Set<String>, listed: [Installation]) {
        self.init(date: date, apps: apps, gone: listed.filter { $0.date < date && !present.contains($0.id) }.map(\.id).sorted())
    }

    /// Whether the iPhone has to hear of `next`. Not every look at a device is news.
    public func isOutdated(by next: Sighting, listed: [Installation]) -> Bool {
        if next.apps.map(\.news) != apps.map(\.news) { return true }
        // It may have been installed and deleted again since the last time.
        return next.gone.contains { id in !gone.contains(id) || listed.contains { $0.id == id && $0.date > date } }
    }
}

private extension Installation {
    var news: [AnyHashable] { [id, name, version, mark] }
}

/// iOS only tells whether some app opens a URL scheme, and only for schemes that Sign has to name in advance. iOS 27
/// ignores all after the 25th, older versions after the 50th. One is for LocalDevVPN, and apps that Sign signs get the others.
public enum Slots {
    public static let all = 0..<24

    public static func scheme(_ slot: Int) -> String { String(format: "signapp-%02d", slot) }

    /// The iPhone starts at the bottom and the Mac at the top, so they do not take the same one between two syncs.
    public static func free(_ used: Set<Int>, for role: Role) -> Int? {
        let all = Array(all)
        return (role == .phone ? all : all.reversed()).first { !used.contains($0) }
    }
}

extension Encodable {
    /// Changes with the content.
    var contentDigest: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return ((try? encoder.encode(self)).map { Data(SHA256.hash(data: $0)).hex }) ?? ""
    }
}
