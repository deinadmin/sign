import AppKit

struct AppInfo: Decodable, Identifiable, Equatable {
    let path, name, bundleID, version, build, minOS: String
    let size, extensions: Int
    let hasWatch, encrypted: Bool
    let icon: Data?
    var date: Double?
    /// Only for signed apps: false if it was saved without a certificate.
    var installable: Bool?
    /// Only for signed apps: when the provisioning profile ends, and which one it is.
    var expires: Double?
    var profile: String?

    var id: String { path }
    var image: NSImage? { icon.flatMap(IconCache.image) }
    var sizeText: String { Int64(size).formatted(.byteCount(style: .file)) }
    var dateText: String { date.map { Date(timeIntervalSince1970: $0).formatted(.relative(presentation: .named)) } ?? "" }
    static func == (a: AppInfo, b: AppInfo) -> Bool { a.path == b.path && a.date == b.date && a.size == b.size }
}

/// A signed app that is open on the install screen.
struct Installable: Decodable {
    let path, name, version: String
    let icon: Data?
    let warnings, devices: [String]
    let allDevices: Bool
    /// False if it was saved without a certificate.
    let installable: Bool
    let note: String?
    let originalRemoved: Bool

    var image: NSImage? { icon.flatMap(IconCache.image) }
    func allows(_ device: Device) -> Bool { allDevices || devices.contains(device.id) }
}

struct Device: Decodable, Identifiable, Equatable {
    let id, name, model, type, os, link: String
    let online: Bool

    var isMac: Bool { type.hasPrefix("Mac") }
    var symbol: String {
        if isMac {
            return switch model {
            case "Mac mini": "macmini"
            case "Mac Studio": "macstudio"
            case "Mac Pro": "macpro.gen3"
            case "iMac": "desktopcomputer"
            default: "macbook"
            }
        }
        return model.hasPrefix("iPad") ? "ipad" : "iphone"
    }
    var shortModel: String { model.components(separatedBy: " (").first ?? model }
    var detail: String {
        [shortModel, os.isEmpty ? "" : "\(isMac ? "macOS" : "iOS") \(os)", link].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct Identity: Decodable, Identifiable, Equatable {
    let id, name, kind, team, profileName, appID, path: String
    let expires: Double
    let days: Int
    let problem: String?
    let allDevices: Bool
    let devices: [String]
    /// Apple checks the bundle IDs of apps signed with it.
    let ppq: Bool

    /// The bundle ID it is for, if it is only for one app: "TEAM.com.example" -> "com.example"
    var bundleID: String? {
        guard !appID.contains("*"), let dot = appID.firstIndex(of: ".") else { return nil }
        return String(appID[appID.index(after: dot)...])
    }
    /// "Apple Distribution: Jane Doe (TEAM)" -> "Jane Doe"
    var owner: String {
        let tail = name.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
        return (tail.isEmpty ? name : tail).replacing(/\s*\([A-Z0-9]{10}\)$/, with: "")
    }
    var expiryDate: Date { Date(timeIntervalSince1970: expires) }
}

/// A key that cannot be used yet: locked, or without a matching profile.
struct IncompleteKey: Decodable, Identifiable, Equatable {
    let id, name, path: String
    let locked: Bool
}

enum Trust: Equatable {
    case checking, valid, revoked, expired, unknown
}

struct Tweak: Decodable, Identifiable, Equatable {
    let path: String
    let size: Int
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var symbol: String {
        switch (path as NSString).pathExtension.lowercased() {
        case "deb": "shippingbox"
        case "framework", "bundle": "folder"
        default: "puzzlepiece.extension"
        }
    }
}

struct LinkState: Decodable, Equatable {
    let status: String  // starting, ready, failed
    let url, error, activity: String?
    let progress: Double
    let code: [String]?
    /// Why the pairing page cannot install Sign.
    var note: String?
}

struct InstallState: Decodable, Equatable {
    let state: String  // running, done, failed
    let detail: String
}

/// Everything the user can change before signing.
struct Draft {
    enum Icon: Equatable {
        case file(URL)
        case inApp(Contents.Icon)

        var id: String {
            switch self {
            case .file(let url): url.path
            case .inApp(let icon): icon.id
            }
        }
        var image: NSImage? {
            switch self {
            case .file(let url): IconCache.image(at: url)
            case .inApp(let icon): icon.image
            }
        }
    }

    let app: AppInfo
    var name, bundleID, version, build, minOS: String
    var icon: Icon?
    var tweaks: Set<String> = []
    var options: SigningOptions
    var noExtensions = false
    var entitlements: URL?
    /// Load commands, and paths inside the app.
    var removedDylibs: Set<String> = [], removedFiles: Set<String> = []
    /// The bundle ID Sign filled in. It may be replaced as long as nobody changed it.
    private var suggestedID: String

    init(_ app: AppInfo, _ defaults: SigningDefaults) {
        self.app = app
        (name, bundleID, version, build, minOS) = (defaults.name(for: app), app.bundleID, app.version, app.build, app.minOS)
        (options, suggestedID) = (defaults.options, app.bundleID)
    }

    mutating func suggestBundleID(_ defaults: SigningDefaults, _ identity: Identity?) {
        guard bundleID == suggestedID else { return }
        suggestedID = defaults.bundleID(for: app, signedBy: options.needsCertificate ? identity : nil)
        bundleID = suggestedID
    }

    var image: NSImage? { icon?.image ?? app.image }
    var removals: Int { removedDylibs.count + removedFiles.count }

    /// For `ipa.Options` in Python.
    var parameters: [String: Any] {
        var all: [String: Any] = [
            "name": name, "bundle_id": bundleID, "version": version, "build": build, "min_ios": minOS, "tweaks": tweaks.sorted(),
            "no_extensions": noExtensions, "remove_dylibs": removedDylibs.sorted(), "remove_files": removedFiles.sorted(),
        ]
        switch icon {
        case .file(let url): all["icon"] = url.path
        case .inApp(let icon): all["icon_file"] = icon.file
        case nil: break
        }
        if let entitlements { all["entitlements"] = entitlements.path }
        return all.merging(options.parameters) { $1 }
    }

    /// Mirrors `check_field` in core.py, so mistakes show up while typing.
    var problem: String? {
        if name.trimmed.isEmpty { return "The name cannot be empty." }
        if bundleID.trimmed.wholeMatch(of: /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/) == nil {
            return "The bundle ID needs the form com.example.app."
        }
        let number = /[0-9A-Za-z][0-9A-Za-z.\-+]*/
        if version.trimmed.wholeMatch(of: number) == nil || build.trimmed.wholeMatch(of: number) == nil {
            return "Version and build need the form 1.2.3."
        }
        if !minOS.trimmed.isEmpty, minOS.trimmed.wholeMatch(of: /\d+(\.\d+){0,2}/) == nil {
            return "Minimum iOS needs the form 16.0."
        }
        return nil
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
