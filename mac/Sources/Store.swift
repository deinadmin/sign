import AppKit
import Observation
import SignSync
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case library, store, certificates, tweaks
    var id: Self { self }
    var title: String {
        switch self {
        case .library: "Library"
        case .store: "Store"
        case .certificates: "Certificates"
        case .tweaks: "Tweaks"
        }
    }
    var symbol: String {
        switch self {
        case .library: "square.stack"
        case .store: "bag"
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
    var pane: Pane = Pane(rawValue: UserDefaults.standard.string(forKey: "pane") ?? "") ?? .library {
        didSet { device = nil }
    }
    /// The device whose page is open instead of a pane.
    var device: DeviceEntry.ID?
    /// The part of the library that is open.
    var shelf: Shelf = .imported
    var phase: Phase = .empty
    var draft: Draft?
    /// What is inside the app of the draft. Nil until it is read.
    private(set) var contents: Contents?
    /// What the draft of the next app starts with.
    var defaults = SigningDefaults.load() {
        didSet { if defaults != oldValue { defaults.save() } }
    }
    var error: String?
    private(set) var setup: Setup?

    private(set) var devices: [Device] = []
    /// The apps on the paired devices.
    @ObservationIgnored private(set) var inventory: Inventory!
    private(set) var devicesLoaded = false
    /// This Mac, if it can run iOS apps. It is not in `devices`: it needs no connection and no Xcode.
    private(set) var mac: Device?
    private(set) var identities: [Identity] = []
    private(set) var incomplete: [IncompleteKey] = []
    private(set) var certificatesLoaded = false
    private(set) var trust: [Identity.ID: Trust] = [:]
    private(set) var tweaks: [Tweak] = []
    private(set) var importedApps: [AppInfo] = []
    private(set) var signedApps: [AppInfo] = []
    private(set) var appsLoaded = false
    /// Which one of several apps is being signed.
    private(set) var batch: (index: Int, count: Int)?
    var isEnteringLink = false
    private(set) var link: LinkState?
    private(set) var installs: [Device.ID: InstallState] = [:]
    private(set) var serviceStopped = false
    let catalog = Catalog()
    let sync: SyncCenter
    /// The link in the pairing code. It only exists while the sheet is open.
    private(set) var pairing: LinkState?
    /// The sheet shows the code although something is paired already.
    private(set) var isAddingPhone = false
    /// Installations of the iPhone app from the page of a device.
    private(set) var companions: [Device.ID: InstallState] = [:]
    var isPairing = false {
        didSet { if oldValue, !isPairing { closePairing() } }
    }
    /// Needs `devicectl` from Xcode. The QR code works without it.
    private(set) var canInstallDirectly = true

    var identityID = UserDefaults.standard.string(forKey: "identity") {
        didSet { UserDefaults.standard.set(identityID, forKey: "identity") }
    }
    var identity: Identity? {
        identities.first { $0.id == identityID && $0.problem == nil } ?? identities.first { $0.problem == nil }
    }

    let bridge = Bridge()
    /// Counts the apps that were opened. Only the last one gets on the screen.
    private var openings = 0
    private var started = false
    private(set) var windowIsOpen = false

    // MARK: Start

    init() {
        sync = SyncCenter(bridge: bridge, catalog: catalog)
        inventory = Inventory(self)
        #if DEBUG
        device = UserDefaults.standard.string(forKey: "device")
        #endif
        sync.look = { [weak self] in self?.inventory.sighting(of: $0) }
        sync.onError = { [weak self] in self?.error = $0 }
        sync.onChange = { [weak self] in self?.reload() }
        catalog.onEdit = { [weak self] in self?.sync.syncSoon() }
        if !UserDefaults.standard.bool(forKey: "setupDone") { setup = Setup(self) }
        catalog.onError = { [weak self] in self?.error = $0 }
        catalog.onDownload = { [weak self] file in
            guard let self else { return }
            // Do not take the user away from something else.
            guard pane == .store, device == nil, setup == nil, case .empty = phase else { return attempt { try await self.loadApps() } }
            openIPA(file)
        }
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        bridge.onEvent = { [weak self] name, line in self?.handle(name, line) }
        bridge.onExit = { [weak self] in self?.serviceStopped = true }
        if setup == nil { restart() }
    }

    // MARK: Window

    func windowOpened() {
        guard !windowIsOpen else { return }
        windowIsOpen = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        guard started else {
            started = true
            return start()
        }
        guard bridge.isRunning else { return }
        watchDevices()
        reload()
        sync.sync()
        if case .installing = phase, link == nil { newLink() }
    }

    /// In the menu bar nothing polls and no link stays open. Only a running installation may finish.
    func windowClosed() {
        windowIsOpen = false
        isPairing = false
        watchDevices()
        closeIdleSession()
    }

    private func watchDevices() {
        guard canInstallDirectly, bridge.isRunning else { return }
        let on = windowIsOpen
        attempt { try await self.bridge.run("devices.watch", ["on": on]) }
    }

    private func closeIdleSession() {
        if !windowIsOpen, link != nil, case .installing = phase, !isTransferring { done() }
    }

    // MARK: Pairing

    /// Shows paired iPhones, or right away the code for the first or `another` one.
    func pair(another: Bool = false) {
        guard setup == nil else { return }
        isPairing = true
        isAddingPhone = another
        if sync.connection == .ready, another || sync.phones.isEmpty { newPairingLink() }
    }

    func newPairingLink() {
        attempt {
            // The page also installs the iPhone app, signed with this certificate.
            try await self.bridge.run("pair.open", self.identity.map { ["identity": $0.id] } ?? [:])
            if !self.isPairing { self.closePairing() }  // closed in the meantime
        }
    }

    func closePairing() {
        pairing = nil
        sync.endPairing()
        guard bridge.isRunning else { return }
        Task { try? await bridge.run("pair.close") }
    }

    /// Every device once. Paired ones that are also reachable for installing come first, then the other paired ones.
    var deviceEntries: [DeviceEntry] {
        var known: Set<Device.ID> = []
        let phones = sync.phones.map { phone in
            let device = phone.device(in: devices.filter { !known.contains($0.id) })
            if let device { known.insert(device.id) }
            return DeviceEntry(device: device, phone: phone)
        }
        let others = devices.filter { !known.contains($0.id) }.map { DeviceEntry(device: $0, phone: nil) }
        return phones.filter(\.isOnline) + phones.filter { !$0.isOnline } + others.filter(\.isOnline) + others.filter { !$0.isOnline }
    }

    /// The device whose page is open. Its ID can change when it gets paired.
    var openDevice: DeviceEntry? {
        device.flatMap { id in deviceEntries.first { $0.id == id || $0.phone?.id == id || $0.device?.id == id } }
    }

    // MARK: The iPhone app

    /// The certificate to install Sign on a device with: the selected one, or another that includes the device.
    func identity(for device: Device) -> Identity? {
        ([identity].compactMap { $0 } + identities).first { $0.problem == nil && ($0.allDevices || $0.devices.contains(device.id)) }
    }

    func installCompanion(on device: Device) {
        guard let identity = identity(for: device), companions[device.id]?.state != "running" else { return }
        companions[device.id] = InstallState(state: "running", detail: "")
        Task {
            do { try await bridge.run("companion.install", ["udid": device.id, "identity": identity.id]) } catch {
                companions[device.id] = InstallState(state: "failed", detail: error.localizedDescription)
            }
        }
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
        catalog.open(Runtime.library)
        watchDevices()
        reload()
        attempt { self.mac = try await self.bridge.call("mac.info", as: Device?.self) }
        sync.start()
        inventory.start()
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
        withAnimation(.smooth(duration: 0.5)) { setup = nil; pane = .library }
    }

    func inspect(_ folder: URL) async throws -> Setup.Contents {
        try await bridge.call("library.inspect", ["path": folder.path])
    }

    func adopt(_ folder: URL) async throws {
        try await bridge.run("library.adopt", ["path": folder.path])
        try await loadCertificates()
        try await loadTweaks()
        try await loadApps()
        catalog.open(Runtime.library)
        sync.syncSoon()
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
            let before = Set(devices.filter(\.online).map(\.id))
            withAnimation(.smooth) { devices = list.items; devicesLoaded = true }
            sync.devices = list.items
            inventory.appeared(Set(list.items.filter(\.online).map(\.id)).subtracting(before))
        case "progress":
            if case .signing = phase, let step = data(String.self) { withAnimation(.smooth) { phase = .signing(step) } }
        case "link":
            let before = link?.activity
            withAnimation(.smooth) { link = data(LinkState.self) }
            if link?.activity == "downloaded", before != "downloaded" { inventory.linkUsed() }
            closeIdleSession()
        case "pairing":
            if isPairing { withAnimation(.smooth) { pairing = data(LinkState.self) } }
        case "companions":
            let before = companions
            withAnimation(.smooth) { companions.merge(data([String: InstallState].self) ?? [:]) { $1 } }
            inventory.installed(before, companions)
        case "updates":
            inventory.handle(data([String: InstallState].self) ?? [:])
        case "pairing.hello":
            struct Hello: Decodable { let hello: Data?; let link: String? }
            if isPairing, let hello = data(Hello.self) { sync.greet(hello.hello, hello.link) }
        case "installs":
            let before = installs
            withAnimation(.smooth) { installs = data([String: InstallState].self) ?? [:] }
            inventory.installed(before, installs)
            closeIdleSession()
        default: break
        }
    }

    // MARK: Files

    /// Everything can be dropped anywhere.
    func open(_ urls: [URL]) {
        guard setup == nil else { return }
        let types = ["ipa", "tipa"]
        openIPAs(urls.filter { types.contains($0.pathExtension.lowercased()) })
        for url in urls {
            switch url.pathExtension.lowercased() {
            case let type where types.contains(type): break
            case "dylib", "deb", "framework", "bundle": addTweak(url)
            case "p12", "pfx", "mobileprovision", "zip": addCertificate(url)
            case let type where draft != nil && ["png", "jpg", "jpeg", "heic"].contains(type): draft?.icon = .file(url)
            default:
                if url.hasDirectoryPath { addCertificate(url) } else {
                    error = "“\(url.lastPathComponent)” cannot be used here. Drop an IPA, a tweak or a certificate."
                }
            }
        }
    }

    func chooseIPA() {
        openIPAs(Self.choose("Open", ["ipa", "tipa"], several: true))
    }

    func chooseTweak() {
        if let url = Self.choose("Add", ["dylib", "deb", "framework", "bundle"]).first { addTweak(url) }
    }

    func chooseCertificate() {
        if let url = Self.choose("Add", ["p12", "pfx", "mobileprovision", "zip"], folders: true).first { addCertificate(url) }
    }

    func chooseIcon() {
        if let url = Self.choose("Use Icon", ["png", "jpg", "jpeg", "heic"]).first { draft?.icon = .file(url) }
    }

    func chooseEntitlements() {
        if let url = Self.choose("Use File", ["entitlements", "plist", "xml"]).first { draft?.entitlements = url }
    }

    private static func choose(_ prompt: String, _ extensions: [String], folders: Bool = false, several: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = folders
        panel.allowsMultipleSelection = several
        return panel.runModal() == .OK ? panel.urls : []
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
            self.sync.syncSoon()
        }
    }

    func deleteCertificate(_ id: String) {
        attempt {
            try await self.bridge.run("certs.delete", ["id": id])
            try await self.loadCertificates()
            self.sync.syncSoon()
        }
    }

    func unlock(_ key: IncompleteKey, password: String) async -> String? {
        do {
            try await bridge.run("certs.unlock", ["id": key.id, "password": password])
            try await loadCertificates()
            sync.syncSoon()
            return nil
        } catch { return error.localizedDescription }
    }

    /// "Carl's iPad", or a count for devices this Mac does not know.
    func deviceNames(_ identity: Identity) -> String {
        if identity.allDevices { return "All devices" }
        let known = ([mac].compactMap { $0 } + devices).filter { identity.devices.contains($0.id) }.map(\.name)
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
        if case .editing = phase, pane == .library, device == nil {} else { pane = .tweaks }
        attempt {
            let path = try await self.bridge.call("tweaks.add", ["path": url.path], as: String.self)
            try await self.loadTweaks()
            if case .editing = self.phase, self.pane == .library, self.device == nil { self.draft?.tweaks.insert(path) }
        }
    }

    func deleteTweak(_ tweak: Tweak) {
        attempt {
            try await self.bridge.run("tweaks.delete", ["path": tweak.path])
            try await self.loadTweaks()
        }
    }

    // MARK: Library

    func loadApps() async throws {
        struct Reply: Decodable { let items: [AppInfo] }
        let items = try await bridge.call("signed.list", as: Reply.self).items
        let imported = try await bridge.call("imported.list", as: Reply.self).items
        withAnimation(.smooth) { (signedApps, importedApps, appsLoaded) = (items, imported, true) }
        catalog.findDownloads()
    }

    /// One app opens right away. Several ones only get into the library.
    private func openIPAs(_ urls: [URL]) {
        if case .signing = phase {} else if urls.count == 1 { return openIPA(urls[0]) }
        guard !urls.isEmpty else { return }
        importIPAs(urls)
    }

    private func importIPAs(_ urls: [URL]) {
        if case .empty = phase { withAnimation(.smooth) { pane = .library } }
        attempt {
            var problems: [String] = []
            for url in urls {
                do { try await self.bridge.run("imported.add", ["path": url.path]) } catch {
                    problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            try await self.loadApps()
            if problems.count < urls.count { withAnimation(.smooth) { self.shelf = .imported } }
            if !problems.isEmpty { self.error = problems.joined(separator: "\n") }
        }
    }

    /// Loads an IPA file from the web into the library.
    func download(_ link: String) {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let url = URL(string: text.contains("://") ? text : "https://" + text), url.scheme == "https", url.host()?.contains(".") == true else {
            error = "Enter an address that starts with https://"
            return
        }
        withAnimation(.smooth) {
            shelf = .imported
            if case .empty = phase { pane = .library }
        }
        catalog.download(link: url) { [weak self] file in
            guard let self else { return }
            try await bridge.run("imported.add", ["path": file.path])
            try await loadApps()
        }
    }

    func deleteApps(_ apps: [AppInfo]) {
        attempt {
            var problem: Error?
            for app in apps {
                let method = self.importedApps.contains(app) ? "imported.delete" : "signed.delete"
                do { try await self.bridge.run(method, ["path": app.path]) } catch { problem = error }
            }
            try await self.loadApps()
            if let problem { throw problem }
        }
    }

    /// Moves the downloaded file of an app from the store to the Trash.
    func deleteDownload(_ file: URL) {
        attempt {
            defer { self.catalog.findDownloads() }  // it can be gone already
            try await self.bridge.run("imported.delete", ["path": file.path])
            try await self.loadApps()
        }
    }

    func contents(of app: AppInfo) async -> Contents? {
        try? await bridge.call("ipa.contents", ["path": app.path], as: Contents.self)
    }

    /// The certificate an app was signed with, if it is still here.
    func identity(of app: AppInfo) -> Identity? {
        app.profile.flatMap { profile in identities.first { $0.id.hasSuffix("-" + profile) } }
    }

    func certificateProblem(of app: AppInfo) -> (text: String, isBad: Bool)? {
        guard let expires = app.expires.map(Date.init(timeIntervalSince1970:)) else { return nil }
        if expires < .now { return ("Certificate expired", true) }
        if let identity = identity(of: app) {
            if trust[identity.id] == .revoked { return ("Certificate revoked", true) }
            if trust[identity.id] == .expired { return ("Certificate expired", true) }
        }
        guard expires < .now + 14 * 86400 else { return nil }
        return ("Certificate expires \(expires.formatted(.relative(presentation: .named)))", false)
    }

    // MARK: Sign and install

    /// Imports the app if it is not in the library yet, and shows its options. `note` tells why an update needs a look.
    func openIPA(_ url: URL, updating installed: Installation? = nil, note: String? = nil) {
        if case .signing = phase { return }
        closeSession()
        openings += 1
        let opening = openings
        // Most apps open faster than the screen fades to a spinner and on to the options.
        let waiting = Task {
            try await Task.sleep(for: .seconds(0.3))
            if opening == openings { withAnimation { pane = .library; phase = .opening } }
        }
        Task {
            do {
                let path = try await bridge.call("imported.add", ["path": url.path], as: String.self)
                let app = try await bridge.call("ipa.open", ["path": path], as: AppInfo.self)
                waiting.cancel()
                guard opening == openings else { return try await loadApps() }
                if path != url.path { shelf = .imported }
                contents = nil
                withAnimation {
                    (draft, pane, phase) = (newDraft(app, updating: installed), .library, .editing)
                    draft?.note = note
                }
                let shown = ContinuousClock.now
                let contents = try await bridge.call("ipa.contents", ["path": app.path], as: Contents.self)
                try? await Task.sleep(until: shown + .seconds(0.5))  // they change the page, so not while it fades in
                if draft?.app.path == app.path { self.contents = contents }
                try await loadApps()
            } catch {
                waiting.cancel()
                if opening == openings {
                    withAnimation {
                        pane = .library
                        // The app that was open before is still there, but its session is closed.
                        switch phase {
                        case .opening, .installing: phase = draft == nil ? .empty : .editing
                        default: break
                        }
                    }
                }
                self.error = error.localizedDescription
            }
        }
    }

    func newDraft(_ app: AppInfo, updating installed: Installation? = nil) -> Draft {
        var draft = Draft(app, defaults)
        draft.suggestBundleID(defaults, identity)
        if let installed { draft.replace(installed, like: inventory.recipe(for: installed.id)) }
        return draft
    }

    /// Back to the app as it was opened.
    func resetDraft() {
        guard let old = draft else { return }
        withAnimation(.smooth) {
            draft = newDraft(old.app, updating: old.update)
            draft?.note = old.note
        }
    }

    func suggestBundleID() { draft?.suggestBundleID(defaults, identity) }

    func sign() {
        guard case .editing = phase, let draft, draft.problem == nil, let parameters = parameters(for: draft) else { return }
        withAnimation { phase = .signing("Unpacking") }
        let shown = ContinuousClock.now
        Task {
            do {
                let result = try await bridge.call("ipa.sign", parameters, as: Installable.self)
                inventory.remember(draft)
                // A small app is done before this screen has faded in. The next one would cut it off.
                try? await Task.sleep(until: shown + .seconds(0.8))
                shelf = .signed
                show(result)
                try await loadApps()
            } catch {
                withAnimation(.smooth) { phase = .editing }
                self.error = error.localizedDescription
            }
        }
    }

    /// For `ipa.sign` in Python. Nil if the certificate is missing.
    private func parameters(for draft: Draft) -> [String: Any]? {
        var parameters: [String: Any] = ["path": draft.app.path, "options": inventory.options(for: draft)]
        if draft.options.needsCertificate {
            guard let identity else { return nil }
            parameters["identity"] = identity.id
        }
        return parameters
    }

    var canSignWithDefaults: Bool { !defaults.options.needsCertificate || identity != nil }

    /// Signs several apps one after the other, with the options from the settings.
    func sign(_ apps: [AppInfo]) {
        guard case .empty = phase, !apps.isEmpty, canSignWithDefaults else { return }
        phase = .signing("Unpacking")
        Task {
            var problems: [String] = []
            for (index, app) in apps.enumerated() {
                let draft = newDraft(app)
                withAnimation(.smooth) { (self.draft, batch, phase) = (draft, (index + 1, apps.count), .signing("Unpacking")) }
                do {
                    if let problem = draft.problem { throw BridgeError(message: problem) }
                    guard let parameters = parameters(for: draft) else { throw BridgeError(message: "The certificate is missing.") }
                    try await bridge.run("ipa.sign", parameters)
                    inventory.remember(draft)
                } catch { problems.append("\(app.name): \(error.localizedDescription)") }
            }
            try? await bridge.run("install.close")  // every app opens for installing
            try? await loadApps()
            withAnimation(.smooth) {
                if problems.count < apps.count { shelf = .signed }
                (draft, batch, phase) = (nil, nil, .empty)
            }
            if !problems.isEmpty { error = problems.joined(separator: "\n") }
        }
    }

    func install(_ app: AppInfo) {
        if case .signing = phase { return }
        attempt {
            let result = try await self.bridge.call("signed.open", ["path": app.path], as: Installable.self)
            self.draft = nil
            self.show(result)
        }
    }

    private func show(_ result: Installable) {
        link = nil
        installs = [:]
        withAnimation(.smooth(duration: 0.5)) { pane = .library; phase = .installing(result) }
        if windowIsOpen { newLink() }
    }

    func newLink() {
        guard case .installing(let app) = phase, app.installable else { return }
        attempt { try await self.bridge.run("install.link") }
    }

    func install(on device: Device) {
        attempt { try await self.bridge.run("install.device", ["udid": device.id]) }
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
