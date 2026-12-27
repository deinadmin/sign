import AppKit

struct AppInfo: Decodable, Identifiable, Equatable {
    let path, name, bundleID, version, build, minOS: String
    let size, extensions: Int
    let hasWatch, encrypted: Bool
    let icon: Data?
    var date: Double?

    var id: String { path }
    var image: NSImage? { icon.flatMap(NSImage.init(data:)) }
    var sizeText: String { Int64(size).formatted(.byteCount(style: .file)) }
    static func == (a: AppInfo, b: AppInfo) -> Bool { a.path == b.path && a.date == b.date && a.size == b.size }
}

/// A signed app that is open on the install screen.
struct Installable: Decodable {
    let path, name, version: String
    let icon: Data?
    let warnings, devices: [String]
    let allDevices: Bool

    var image: NSImage? { icon.flatMap(NSImage.init(data:)) }
    func allows(_ device: Device) -> Bool { allDevices || devices.contains(device.id) }
}

struct Device: Decodable, Identifiable, Equatable {
    let id, name, model, os, link: String
    let online: Bool

    var symbol: String { model.hasPrefix("iPad") ? "ipad" : "iphone" }
    var shortModel: String { model.components(separatedBy: " (").first ?? model }
    var detail: String {
        [shortModel, os.isEmpty ? "" : "iOS \(os)", link].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct Identity: Decodable, Identifiable, Equatable {
    let id, name, kind, team, profileName, appID, path: String
    let expires: Double
    let days: Int
    let problem: String?
    let allDevices: Bool
    let devices: [String]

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
}

struct InstallState: Decodable, Equatable {
    let state: String  // running, done, failed
    let detail: String
}

/// Everything the user can change before signing.
struct Draft {
    let app: AppInfo
    var name, bundleID, version, build, minOS: String
    var icon: URL?
    var tweaks: Set<String> = []
    var anyDevice = true
    var noExtensions = false, noWatch = false, fileSharing = false, promotion = false

    init(_ app: AppInfo) {
        self.app = app
        (name, bundleID, version, build, minOS) = (app.name, app.bundleID, app.version, app.build, app.minOS)
    }

    var image: NSImage? { icon.flatMap { NSImage(contentsOf: $0) } ?? app.image }

    var options: [String: Any] {
        ["name": name, "bundle_id": bundleID, "version": version, "build": build, "min_ios": minOS,
         "icon": icon?.path ?? NSNull(), "tweaks": tweaks.sorted(), "any_device": anyDevice,
         "no_extensions": noExtensions, "no_watch": noWatch, "file_sharing": fileSharing, "promotion": promotion]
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
