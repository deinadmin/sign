import AppKit

/// How an app is signed, apart from its name, icon and tweaks. The raw values are those of `CHOICES` in ipa.py.
struct SigningOptions: Codable, Equatable {
    enum Appearance: String, Codable { case original = "", light = "Light", dark = "Dark" }
    enum LiquidGlass: String, Codable { case original = "", on, off }
    enum InjectPath: String, Codable { case rpath = "@rpath", executable = "@executable_path" }
    enum InjectFolder: String, Codable { case frameworks = "Frameworks", app = "" }
    enum Signature: String, Codable { case certificate, adhoc, none }

    var appearance = Appearance.original
    var liquidGlass = LiquidGlass.original
    var fileSharing = false, documentBrowser = false, promotion = false, gameMode = false, fullscreen = false
    var anyDevice = true
    var noWatch = false, noURLSchemes = false, noProfile = false
    var injectPath = InjectPath.rpath
    var injectFolder = InjectFolder.frameworks
    var injectExtensions = false, elleKit = false
    var signature = Signature.certificate
    var removeOriginal = false

    var needsCertificate: Bool { signature == .certificate }

    /// For `ipa.Options` in Python.
    var parameters: [String: Any] {
        ["appearance": appearance.rawValue, "liquid_glass": liquidGlass.rawValue, "file_sharing": fileSharing,
         "document_browser": documentBrowser, "promotion": promotion, "game_mode": gameMode, "fullscreen": fullscreen,
         "any_device": anyDevice, "no_watch": noWatch, "no_url_schemes": noURLSchemes, "no_profile": noProfile && needsCertificate,
         "inject_path": injectPath.rawValue, "inject_folder": injectFolder.rawValue, "inject_extensions": injectExtensions,
         "ellekit": elleKit, "signature": signature.rawValue, "remove_original": removeOriginal]
    }
}

/// What every app starts with. Changed in the settings.
struct SigningDefaults: Codable, Equatable {
    var options = SigningOptions()
    var prefix = "", suffix = ""
    /// Other names and bundle IDs for certain apps.
    var names: [String: String] = [:]
    var bundleIDs: [String: String] = [:]
    /// Adds `ppqSuffix` to the bundle ID if Apple checks the apps of a certificate.
    var ppqProtection = true
    var ppqSuffix = Self.randomSuffix()

    static func randomSuffix() -> String { String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! }) }

    func name(for app: AppInfo) -> String { prefix + (names[app.name] ?? app.name) + suffix }

    func bundleID(for app: AppInfo, signedBy identity: Identity?) -> String {
        if let other = bundleIDs[app.bundleID] { return other }
        return ppqProtection && !ppqSuffix.isEmpty && identity?.ppq == true ? "\(app.bundleID).\(ppqSuffix)" : app.bundleID
    }

    private static let key = "signingDefaults"

    /// Options that did not exist when the settings were saved keep their standard value.
    static func load() -> SigningDefaults {
        let fresh = SigningDefaults()
        guard let saved = UserDefaults.standard.data(forKey: key).flatMap(object), let base = (try? JSONEncoder().encode(fresh)).flatMap(object),
              let data = try? JSONSerialization.data(withJSONObject: merge(base, saved)),
              let defaults = try? JSONDecoder().decode(SigningDefaults.self, from: data) else {
            fresh.save()  // keeps the random suffix
            return fresh
        }
        return defaults
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }

    private static func merge(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        old.merging(new) { a, b in
            guard let a = a as? [String: Any], let b = b as? [String: Any] else { return b }
            return merge(a, b)
        }
    }
}

/// What is inside an app: parts that can be removed, and other icons.
struct Contents: Decodable {
    struct Icon: Decodable, Identifiable, Equatable {
        let name, file: String
        let data: Data
        var id: String { file }
        var image: NSImage? { IconCache.image(data) }
    }

    let dylibs, frameworks, plugins: [String]
    let systemDylibs: Int
    let icons: [Icon]
}
