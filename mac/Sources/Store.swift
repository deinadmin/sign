import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case sign, apps, certificates, tweaks
    var id: Self { self }
    var title: String {
        switch self {
        case .sign: "Sign"
        case .apps: "Signed Apps"
        case .certificates: "Certificates"
        case .tweaks: "Tweaks"
        }
    }
    var symbol: String {
        switch self {
        case .sign: "signature"
        case .apps: "square.stack"
        case .certificates: "checkmark.seal"
        case .tweaks: "puzzlepiece.extension"
        }
    }
}

enum Phase {
    case empty, opening, editing
    case signing(String)
    case installing(Installable)

    var key: Int {
        switch self {
        case .empty: 0
        case .opening: 1
        case .editing: 2
        case .signing: 3
        case .installing: 4
        }
    }
}

private struct Event<T: Decodable>: Decodable { let data: T }

@Observable
final class Store {
    var pane: Pane = Pane(rawValue: UserDefaults.standard.string(forKey: "pane") ?? "") ?? .sign
    var phase: Phase = .empty
    var draft: Draft?
    var error: String?
    private(set) var setup: Setup?

    private(set) var devices: [Device] = []
    private(set) var devicesLoaded = false
    private(set) var identities: [Identity] = []
    private(set) var incomplete: [IncompleteKey] = []
    private(set) var certificatesLoaded = false
    private(set) var trust: [Identity.ID: Trust] = [:]
    private(set) var tweaks: [Tweak] = []
    private(set) var signedApps: [AppInfo] = []
    private(set) var recents: [AppInfo] = []
    private(set) var link: LinkState?
    private(set) var installs: [Device.ID: InstallState] = [:]
    private(set) var serviceStopped = false
    /// Needs `devicectl` from Xcode. The QR code works without it.
    private(set) var canInstallDirectly = true

    var identityID = UserDefaults.standard.string(forKey: "identity") {
        didSet { UserDefaults.standard.set(identityID, forKey: "identity") }
    }
    var identity: Identity? {
        identities.first { $0.id == identityID && $0.problem == nil } ?? identities.first { $0.problem == nil }
    }

    private let bridge = Bridge()
    private var cameFrom: Pane?

    // MARK: Start

    init() {
        if !UserDefaults.standard.bool(forKey: "setupDone") { setup = Setup(self) }
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        bridge.onEvent = { [weak self] name, line in self?.handle(name, line) }
        bridge.onExit = { [weak self] in self?.serviceStopped = true }
        if setup == nil { restart() }
    }

    func restart() {
        Task {
            if await Runtime.python() == nil { return showSetup(at: .tools) }
            if !Runtime.libraryIsReachable { return showSetup(at: .library) }
            do { try await openService() } catch {
                self.error = error.localizedDescription
                serviceStopped = true
            }
        }
    }

    /// Starts the Python core, or starts it again for another library folder.
    func openService() async throws {
        guard let python = await Runtime.python() else { throw BridgeError(message: "Python 3 was not found.") }
        let developer = await Runtime.xcode()
        canInstallDirectly = developer != nil
        try bridge.start(python: python.path, developer: developer)
        serviceStopped = false
        if case .installing = phase { phase = .empty }
        if case .signing = phase { phase = .editing }
        if canInstallDirectly { attempt { try await self.bridge.run("devices.watch", ["on": true]) } }
        reload()
    }

    // MARK: Setup

    var canShowSetup: Bool {
        if case .signing = phase { return false }
        return setup == nil && !isTransferring
    }

    func showSetup(at step: Setup.Step = .welcome) {
        guard setup == nil else { return }
        withAnimation(.smooth) { setup = Setup(self, at: step) }
    }

    func finishSetup() {
        UserDefaults.standard.set(true, forKey: "setupDone")
        withAnimation(.smooth(duration: 0.5)) { setup = nil; pane = .sign }
    }

    func inspect(_ folder: URL) async throws -> Setup.Contents {
        try await bridge.call("library.inspect", ["path": folder.path])
    }

    func adopt(_ folder: URL) async throws {
        try await bridge.run("library.adopt", ["path": folder.path])
        try await loadCertificates()
        try await loadTweaks()
        try await loadApps()
    }

    /// Picks up files that were changed in Finder or by the `sign` command.
    func reload() {
        guard bridge.isRunning else { return }  // still starting, or stopped
        attempt { try await self.loadCertificates() }
        attempt { try await self.loadTweaks() }
        attempt { try await self.loadApps() }
    }

    private func attempt(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func handle(_ name: String, _ line: Data) {
        func data<T: Decodable>(_ type: T.Type) -> T? {
            let event = try? JSONDecoder().decode(Event<T>.self, from: line)
            return event?.data
        }
        switch name {
        case "devices":
            struct List: Decodable { let items: [Device] }
            guard let list = data(List.self) else { return }
            withAnimation(.smooth) { devices = list.items; devicesLoaded = true }
        case "progress":
            if case .signing = phase, let step = data(String.self) { withAnimation(.smooth) { phase = .signing(step) } }
        case "link":
            withAnimation(.smooth) { link = data(LinkState.self) }
        case "installs":
            withAnimation(.smooth) { installs = data([String: InstallState].self) ?? [:] }
        default: break
        }
    }

    // MARK: Files

    /// Everything can be dropped anywhere.
    func open(_ urls: [URL]) {
        guard setup == nil else { return }
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "ipa", "tipa": openIPA(url)
            case "dylib", "deb", "framework", "bundle": addTweak(url)
            case "p12", "pfx", "mobileprovision", "zip": addCertificate(url)
            case let type where draft != nil && ["png", "jpg", "jpeg", "heic"].contains(type): draft?.icon = url
            default:
                if url.hasDirectoryPath { addCertificate(url) } else {
                    error = "“\(url.lastPathComponent)” cannot be used here. Drop an IPA, a tweak or a certificate."
                }
            }
        }
    }

    func chooseIPA() {
        if let url = Self.choose("Open", ["ipa", "tipa"]) { openIPA(url) }
    }

    func chooseTweak() {
        if let url = Self.choose("Add", ["dylib", "deb", "framework", "bundle"]) { addTweak(url) }
    }

    func chooseCertificate() {
        if let url = Self.choose("Add", ["p12", "pfx", "mobileprovision", "zip"], folders: true) { addCertificate(url) }
    }

    func chooseIcon() {
        if let url = Self.choose("Use Icon", ["png", "jpg", "jpeg", "heic"]) { draft?.icon = url }
    }

    private static func choose(_ prompt: String, _ extensions: [String], folders: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = folders
        return panel.runModal() == .OK ? panel.url : nil
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    // MARK: Certificates

    private func loadCertificates() async throws {
        struct Reply: Decodable { let identities: [Identity]; let incomplete: [IncompleteKey] }
        let reply = try await bridge.call("certs.list", as: Reply.self)
        withAnimation(.smooth) {
            (identities, incomplete, certificatesLoaded) = (reply.identities, reply.incomplete, true)
        }
        for identity in identities where trust[identity.id] == nil { checkTrust(identity) }
    }

    func checkTrust(_ identity: Identity) {
        trust[identity.id] = .checking
        Task {
            let answer = try? await bridge.call("certs.status", ["id": identity.id], as: String?.self)
            withAnimation(.smooth) {
                trust[identity.id] = switch answer ?? nil {
                case "valid": .valid
                case "revoked": .revoked
                case "expired": .expired
                default: .unknown
                }
            }
        }
    }

    func addCertificate(_ url: URL) {
        if setup == nil { pane = .certificates }
        attempt {
            try await self.bridge.run("certs.add", ["path": url.path])
            try await self.loadCertificates()
        }
    }

    func deleteCertificate(_ id: String) {
        attempt {
            try await self.bridge.run("certs.delete", ["id": id])
            try await self.loadCertificates()
        }
    }

    func unlock(_ key: IncompleteKey, password: String) async -> String? {
        do {
            try await bridge.run("certs.unlock", ["id": key.id, "password": password])
            try await loadCertificates()
            return nil
        } catch { return error.localizedDescription }
    }

    /// "Carl's iPad", or a count for devices this Mac does not know.
    func deviceNames(_ identity: Identity) -> String {
        if identity.allDevices { return "All devices" }
        let known = devices.filter { identity.devices.contains($0.id) }.map(\.name)
        let rest = identity.devices.count - known.count
        let other = rest == 0 ? [] : [known.isEmpty ? "\(rest) \(rest == 1 ? "device" : "devices")" : "\(rest) more"]
        return (known + other).joined(separator: ", ")
    }

    // MARK: Tweaks

    private func loadTweaks() async throws {
        struct Reply: Decodable { let items: [Tweak] }
        let items = try await bridge.call("tweaks.list", as: Reply.self).items
        withAnimation(.smooth) {
            tweaks = items
            draft?.tweaks.formIntersection(items.map(\.path))
        }
    }

    func addTweak(_ url: URL) {
        if case .editing = phase, pane == .sign {} else { pane = .tweaks }
        attempt {
            let path = try await self.bridge.call("tweaks.add", ["path": url.path], as: String.self)
            try await self.loadTweaks()
            if case .editing = self.phase, self.pane == .sign { self.draft?.tweaks.insert(path) }
        }
    }

    func deleteTweak(_ tweak: Tweak) {
        attempt {
            try await self.bridge.run("tweaks.delete", ["path": tweak.path])
            try await self.loadTweaks()
        }
    }

    // MARK: Sign and install

    private func loadApps() async throws {
        struct Reply: Decodable { let items: [AppInfo] }
        let items = try await bridge.call("signed.list", as: Reply.self).items
        let recent = try await bridge.call("ipa.recent", as: [AppInfo].self)
        withAnimation(.smooth) { (signedApps, recents) = (items, recent) }
    }

    func openIPA(_ url: URL) {
        if case .signing = phase { return }
        closeSession()
        withAnimation(.smooth) { pane = .sign; phase = .opening }
        Task {
            do {
                let app = try await bridge.call("ipa.open", ["path": url.path], as: AppInfo.self)
                withAnimation(.smooth) { draft = Draft(app); phase = .editing }
            } catch {
                withAnimation(.smooth) { phase = draft == nil ? .empty : .editing }
                self.error = error.localizedDescription
            }
        }
    }

    func sign() {
        guard case .editing = phase, let draft, draft.problem == nil, let identity else { return }
        withAnimation(.smooth) { phase = .signing("Unpacking") }
        Task {
            do {
                let result = try await bridge.call(
                    "ipa.sign", ["path": draft.app.path, "identity": identity.id, "options": draft.options],
                    as: Installable.self)
                show(result, from: .sign)
                try await loadApps()
            } catch {
                withAnimation(.smooth) { phase = .editing }
                self.error = error.localizedDescription
            }
        }
    }

    func install(_ app: AppInfo) {
        if case .signing = phase { return }
        attempt {
            let result = try await self.bridge.call("signed.open", ["path": app.path], as: Installable.self)
            self.draft = nil
            self.show(result, from: .apps)
        }
    }

    private func show(_ result: Installable, from pane: Pane) {
        link = nil
        installs = [:]
        cameFrom = pane
        withAnimation(.smooth(duration: 0.5)) { self.pane = .sign; phase = .installing(result) }
        newLink()
    }

    func newLink() {
        attempt { try await self.bridge.run("install.link") }
    }

    func install(on device: Device) {
        attempt { try await self.bridge.run("install.device", ["udid": device.id]) }
    }

    func deleteApp(_ app: AppInfo) {
        attempt {
            try await self.bridge.run("signed.delete", ["path": app.path])
            try await self.loadApps()
        }
    }

    var isTransferring: Bool {
        installs.values.contains { $0.state == "running" } || link?.activity == "downloading"
    }

    private func closeSession() {
        guard case .installing = phase else { return }
        Task { try? await bridge.run("install.close") }
    }

    /// Leaves the current step: install -> done, editor -> empty.
    func done() {
        closeSession()
        withAnimation(.smooth) {
            if case .installing = phase, let cameFrom { pane = cameFrom }
            phase = .empty
            draft = nil
        }
    }

    /// Back to the options of the app that was just signed.
    func editAgain() {
        guard draft != nil else { return }
        closeSession()
        withAnimation(.smooth) { phase = .editing }
    }
}
