import AppKit
import Network
import Observation
import ServiceManagement
import SignCloud
import SignSync
import SwiftUI

/// Keeps certificates and sources in step with paired iPhones, through storage in the user's own
/// Cloudflare account. docs/pairing.md explains how it works.
@Observable
final class SyncCenter {
    struct Phone: Codable, Identifiable, Equatable {
        let id: Mailbox.ID
        let name: String
        var model: String?
        let paired: Date
        var seen: Date?
        /// The ID in the list of Xcode. The iPhone cannot read it, so it gets it from here.
        var udid: String?
        /// The apps on it, from the iPhone.
        var installed: [Installation]?
        /// What this Mac last told it about its apps.
        var sighting: Sighting?
        /// When it got the file that lets it install apps by itself.
        var access: Date?

        /// The same device in the list of Xcode.
        func device(in devices: [Device]) -> Device? {
            if let udid { return devices.first { $0.id == udid } }
            let same = devices.filter { $0.type == model }
            return same.first { $0.name == name } ?? (same.count == 1 ? same[0] : nil)
        }
    }

    /// Kept in a file. The secret is in the keychain.
    private struct Saved: Codable {
        var installation = UUID().uuidString.prefix(8).lowercased()
        var server: URL?
        var account: Account?
        var phones: [Phone] = []
        var journal = Journal()
        var synced: Date?
        var worker: String { "sign-sync-" + installation }
    }

    enum Connection: Equatable {
        case none, signingIn, choosing([Account]), settingUp, ready
    }

    private(set) var connection = Connection.none
    private(set) var isSyncing = false
    /// Why the last sync did not work.
    private(set) var problem: String?
    /// A paired iPhone deleted this many things that are still here.
    private(set) var question: Int?
    /// iPhones that get a pairing file right now.
    private(set) var preparing: Set<Mailbox.ID> = []
    /// Why that did not work.
    private(set) var accessProblems: [Mailbox.ID: String] = [:]
    /// An iPhone that wants to pair.
    private(set) var guest: PairingGuest?
    /// The iPhone that was paired last, while the sheet is open.
    private(set) var newPhone: Phone?

    var phones: [Phone] { saved.phones }
    var account: Account? { saved.account }
    var lastSync: Date? { saved.synced }
    var worker: String { saved.worker }

    @ObservationIgnored var onError: (String) -> Void = { _ in }
    /// Something arrived from an iPhone.
    @ObservationIgnored var onChange: () -> Void = {}

    /// What this Mac found on an iPhone.
    @ObservationIgnored var look: (Phone) -> Sighting? = { _ in nil }

    @ObservationIgnored var devices: [Device] = [] {
        didSet {
            guard devices != oldValue else { return }
            if identify() { syncSoon() }
            giveAccess()
        }
    }
    private var saved = Saved()
    private let bridge: Bridge
    private let place: MacPlace
    @ObservationIgnored private var secret: Data?
    /// Only until the next sync.
    @ObservationIgnored private var pairingFiles: [Mailbox.ID: Data] = [:]
    @ObservationIgnored private var isPreparing = false
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var choice: CheckedContinuation<Account, Error>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var isAskedAgain = false
    @ObservationIgnored private var isStarted = false
    private static let file = Runtime.support.appending(path: "sync.json")

    init(bridge: Bridge, catalog: Catalog) {
        self.bridge = bridge
        place = MacPlace(bridge: bridge, catalog: catalog)
        if let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode(Saved.self, from: data) { self.saved = saved }
        if saved.server != nil { connection = .ready }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon(after: 15) }  // the network needs a moment
        }
    }

    private func save() {
        do {
            let files = FileManager.default
            try files.createDirectory(at: Runtime.support, withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
        } catch { onError(error.localizedDescription) }
    }

    #if DEBUG
    /// The storage of `make test-sync` on this Mac, and the secret it knows.
    private static let testServer = ProcessInfo.processInfo.environment["SIGN_WORKER"].flatMap(URL.init)
    private static let testSecret = Data(repeating: 1, count: 32)
    #endif

    private func loadSecret() async throws -> Data {
        #if DEBUG
        if Self.testServer != nil { return Self.testSecret }
        #endif
        if let secret { return secret }
        guard let text = try await bridge.call("sync.secret", ["name": saved.installation], as: String?.self), let data = Data(base64URL: text) else {
            throw BridgeError(message: "The key for sync is missing in the keychain. Turn off sync and set it up again.")
        }
        secret = data
        return data
    }

    private func mailboxes(_ phones: [Phone]) async throws -> [Mailbox] {
        guard let server = saved.server, !phones.isEmpty else { return [] }
        let secret = try await loadSecret()
        return phones.map { Mailbox(server: server, id: $0.id, secret: secret) }
    }

    // MARK: Cloudflare

    /// Signs in, sets up the storage and gives the access back.
    func connect() {
        guard connecting == nil else { return }
        connection = .signingIn
        connecting = Task {
            do {
                try await setUp()
                withAnimation(.smooth) { connection = .ready }
            } catch {
                withAnimation(.smooth) { connection = saved.server == nil ? .none : .ready }
                if !(error is CancellationError), !Task.isCancelled { onError(error.localizedDescription) }
            }
            connecting = nil
        }
    }

    func cancelConnecting() {
        choice?.resume(throwing: CancellationError())
        choice = nil
        connecting?.cancel()
    }

    func choose(_ account: Account) {
        choice?.resume(returning: account)
        choice = nil
    }

    private func setUp() async throws {
        #if DEBUG
        if let server = Self.testServer {
            (saved.server, saved.account) = (server, nil)
            return save()
        }
        #endif
        if secret == nil {
            let stored = try await bridge.call("sync.secret", ["name": saved.installation], as: String?.self)
            secret = stored.flatMap(Data.init(base64URL:))
        }
        try await withCloudflare { cloud in
            let accounts = try await cloud.accounts()
            guard let first = accounts.first else { throw CloudError("Cloudflare did not share an account.") }
            var account = first
            if accounts.count > 1 {
                account = try await withCheckedThrowingContinuation {
                    choice = $0
                    withAnimation(.smooth) { connection = .choosing(accounts) }
                }
            }
            withAnimation(.smooth) { connection = .settingUp }
            let secret = self.secret ?? Seal.random(32)
            try await bridge.run("sync.secret", ["name": saved.installation, "value": secret.base64URL])
            self.secret = secret
            let script = try Data(contentsOf: Bundle.main.url(forResource: "worker", withExtension: "js")!)
            let server = try await cloud.deploy(script, name: saved.worker, admin: Mailbox.admin(secret).hex, to: account)
            try await Cloudflare.waitUntilReady(server)
            (saved.server, saved.account) = (server, account)
            save()
        }
    }

    private func withCloudflare(_ work: (Cloudflare) async throws -> Void) async throws {
        let cloud = try await Cloudflare.signIn { url in await MainActor.run { _ = NSWorkspace.shared.open(url) } }
        NSApp.activate()
        do { try await work(cloud) } catch {
            await Task { await cloud.signOut() }.value  // also when this task was canceled
            throw error
        }
        await cloud.signOut()
    }

    /// Deletes the data in the cloud. Everything stays on the devices. `completely` also deletes the Worker, which needs a new sign-in.
    func turnOff(completely: Bool) {
        guard connecting == nil else { return }
        connecting = Task {
            do {
                for box in (try? await mailboxes(phones)) ?? [] { try await box.close(.mac) }
                saved.phones = []
                save()
                if completely, let account = saved.account {
                    withAnimation(.smooth) { connection = .signingIn }
                    try await withCloudflare { try await $0.remove(name: saved.worker, from: account) }
                }
                (saved.server, saved.account, saved.synced, problem, question) = (nil, nil, nil, nil, nil)
                save()
            } catch { if !(error is CancellationError) { onError(error.localizedDescription) } }
            withAnimation(.smooth) { connection = saved.server == nil ? .none : .ready }
            timer?.cancel()
            connecting = nil
        }
    }

    // MARK: Installing without asking

    /// Paired iPhones that are connected with a cable get a pairing file. Each needs it only once. After a problem this
    /// waits until the cable was unplugged, or until the user tries `again`.
    func giveAccess(again id: Mailbox.ID? = nil) {
        if let id {
            accessProblems[id] = nil
            if let index = saved.phones.firstIndex(where: { $0.id == id }) { saved.phones[index].access = nil }
        }
        let waiting = phones.filter { $0.access == nil && $0.udid != nil && pairingFiles[$0.id] == nil }
        guard isStarted, !isPreparing, !waiting.isEmpty else { return }
        isPreparing = true
        Task {
            defer { isPreparing = false }
            let attached = await CablePairing.attached()
            for phone in waiting {
                guard let udid = phone.udid else { continue }
                guard attached.contains(udid) else {
                    if id == phone.id { accessProblems[phone.id] = "Connect the device with a cable." } else { accessProblems[phone.id] = nil }
                    continue
                }
                guard accessProblems[phone.id] == nil else { continue }
                preparing.insert(phone.id)
                defer { preparing.remove(phone.id) }
                let os = devices.first { $0.id == udid }?.os ?? ""
                do {
                    let file = try await CablePairing.make(for: udid, isOld: !os.isEmpty && os.compare("17.4", options: .numeric) == .orderedAscending)
                    pairingFiles[phone.id] = file
                    sync()
                } catch { accessProblems[phone.id] = error.localizedDescription }
            }
        }
    }

    // MARK: Pairing

    /// An iPhone answered to the code. `link` tells whether it knows the key in it.
    func greet(_ hello: Data?, _ link: String?) {
        guard let hello, let link = link.flatMap(PairingLink.init) else { return withAnimation(.smooth) { guest = nil } }
        guard let guest = PairingGuest(link, body: hello) else { return answer(hello, nil) }
        withAnimation(.smooth) { self.guest = guest }
        NSApp.requestUserAttention(.informationalRequest)
    }

    /// `name` is what this Mac calls the device.
    func accept(as name: String) {
        guard let guest, let server = saved.server else { return }
        self.guest = nil
        Task {
            do {
                let box = Mailbox(server: server, id: Mailbox.newID(), secret: try await loadSecret())
                let phone = Phone(id: box.id, name: name, model: guest.model, paired: .now)
                let reply = try guest.answer(Invitation(mac: Host.current().localizedName ?? "Mac", mailbox: box))
                saved.phones.append(phone)
                save()
                identify()
                answer(guest.body, reply)
                withAnimation(.smooth) { newPhone = phone }
                sync()
            } catch {
                answer(guest.body, nil)
                onError(error.localizedDescription)
            }
        }
    }

    /// Finds out the UDIDs of paired devices. Each is remembered, because the list is only there while the window is open.
    @discardableResult private func identify() -> Bool {
        var isNew = false
        for index in saved.phones.indices where saved.phones[index].udid == nil {
            let taken = Set(saved.phones.compactMap(\.udid))
            guard let device = saved.phones[index].device(in: devices.filter { !taken.contains($0.id) }) else { continue }
            saved.phones[index].udid = device.id
            isNew = true
        }
        if isNew { save() }
        return isNew
    }

    /// An iPhone only hears of its apps if something is different than the last time.
    @discardableResult private func updateSightings() -> Bool {
        var isNew = false
        for index in saved.phones.indices {
            guard let next = look(saved.phones[index]) else { continue }
            if let last = saved.phones[index].sighting, !last.isOutdated(by: next, listed: saved.phones[index].installed ?? []) { continue }
            saved.phones[index].sighting = next
            isNew = true
        }
        if isNew { save() }
        return isNew
    }

    /// This Mac looked at a device.
    func devicesChanged() { if updateSightings() { syncSoon() } }

    func decline() {
        guard let guest else { return }
        withAnimation(.smooth) { self.guest = nil }
        answer(guest.body, nil)
    }

    func endPairing() { (guest, newPhone) = (nil, nil) }

    private func answer(_ hello: Data, _ reply: Data?) {
        var parameters = ["hello": hello.base64EncodedString()]
        parameters["reply"] = reply?.base64EncodedString()
        Task { try? await bridge.run("pair.answer", parameters) }
    }

    func unpair(_ phone: Phone) {
        Task {
            do {
                for box in try await mailboxes([phone]) { try await box.close(.mac) }
                withAnimation(.smooth) { forget([phone.id]) }
            } catch { onError(error.localizedDescription) }
        }
    }

    private func forget(_ ids: [Mailbox.ID]) {
        for id in ids { (pairingFiles[id], accessProblems[id]) = (nil, nil) }
        saved.phones.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: Sync

    /// The core runs and the library is open.
    func start() {
        isStarted = true
        sync(thorough: true)
    }

    /// For changes that come in groups.
    func syncSoon(after seconds: Double = 2) {
        guard isStarted, !phones.isEmpty else { return }
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 3))
            if !Task.isCancelled { sync() }
        }
    }

    func sync(_ deletions: Deletions = .ask, thorough: Bool = false) {
        guard isStarted, bridge.isRunning, !phones.isEmpty else { return }
        guard !isSyncing else { return isAskedAgain = true }
        isSyncing = true
        timer?.cancel()
        updateSightings()
        giveAccess()
        let files = pairingFiles
        Task {
            do {
                var journal = saved.journal
                let report = try await Sync.run(
                    &journal, boxes: try await mailboxes(phones), role: .mac, place: place, deletions: deletions, thorough: thorough,
                    udids: Dictionary(uniqueKeysWithValues: phones.compactMap { phone in phone.udid.map { (phone.id, $0) } }),
                    sightings: Dictionary(uniqueKeysWithValues: phones.compactMap { phone in phone.sighting.map { (phone.id, $0) } }),
                    pairingFiles: files)
                saved.journal = journal
                for index in saved.phones.indices {
                    let id = saved.phones[index].id
                    if let file = files[id], report.pairingFiles[id] == file {
                        saved.phones[index].access = .now
                        if pairingFiles[id] == file { pairingFiles[id] = nil }
                    } else if report.udids[id] != nil, report.pairingFiles[id] == nil {
                        saved.phones[index].access = nil  // an older version of the iPhone app left it out
                    }
                }
                saved.synced = .now
                for (id, date) in report.seen {
                    if let index = saved.phones.firstIndex(where: { $0.id == id }) { saved.phones[index].seen = date }
                }
                for (id, apps) in report.installed {
                    if let index = saved.phones.firstIndex(where: { $0.id == id }), saved.phones[index].installed != apps {
                        withAnimation(.smooth) { saved.phones[index].installed = apps }
                        // It may list an app that is not there.
                        if updateSightings() { isAskedAgain = true }
                    }
                }
                forget(report.closed)
                problem = report.problems.first
                if let count = report.question { question = count } else if deletions != .ask || thorough { question = nil }
                if report.added + report.deleted > 0 { onChange() }
            } catch { problem = error.localizedDescription }
            isSyncing = false
            if isAskedAgain {
                isAskedAgain = false
                return sync()
            }
            timer = Task {
                try? await Task.sleep(for: pause, tolerance: pause / 4, clock: .continuous)
                if !Task.isCancelled { sync() }
            }
        }
    }

    /// Looks often only right after pairing and while someone uses Sign on an iPhone.
    private var pause: Duration {
        if phones.contains(where: { $0.paired.timeIntervalSinceNow > -60 }) { return .seconds(5) }
        let isActive = phones.contains { ($0.seen ?? .distantPast).timeIntervalSinceNow > -600 }
        return isActive ? .seconds(60) : ProcessInfo.processInfo.isLowPowerModeEnabled ? .seconds(3600) : .seconds(900)
    }

    // MARK: Start at login

    var opensAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard opensAtLogin != oldValue, opensAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { try opensAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
                onError(error.localizedDescription)
                opensAtLogin = oldValue
            }
        }
    }
}

/// The library of the Mac, as sync sees it.
@MainActor private final class MacPlace: Place {
    let bridge: Bridge
    let catalog: Catalog

    init(bridge: Bridge, catalog: Catalog) { (self.bridge, self.catalog) = (bridge, catalog) }

    var name: String { Runtime.library.path }

    func fingerprint() async -> String {
        guard Runtime.libraryIsReachable else { return "missing" }
        let sources = catalog.sources.map(\.url.absoluteString).joined(separator: "\n")
        return await Self.files(in: Runtime.library) + sources + "\(catalog.canSave)"
    }

    /// Names, sizes and dates of the files `signcli/certs.py` reads. `SKIP` is the same there.
    @concurrent private nonisolated static func files(in library: URL) async -> String {
        let skip: Set = ["signcli", "tweaks", "signed", "downloads", "tests", "bin", "ios", ".git"]
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        guard let files = FileManager.default.enumerator(at: library, includingPropertiesForKeys: Array(keys)) else { return "" }
        var lines: [String] = []
        while let file = files.nextObject() as? URL {
            if files.level == 1, skip.contains(file.lastPathComponent) { files.skipDescendants(); continue }
            guard ["p12", "pfx", "mobileprovision", "txt"].contains(file.pathExtension.lowercased()) else { continue }
            let values = try? file.resourceValues(forKeys: keys)
            lines.append("\(file.path) \(values?.fileSize ?? 0) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return lines.sorted().joined(separator: "\n")
    }

    func snapshot() async throws -> Snapshot {
        // Without the folder everything would look deleted.
        guard Runtime.libraryIsReachable else { return Snapshot([], kinds: []) }
        struct Reply: Decodable {
            struct Pair: Decodable { let p12, profile: Data; let password: String }
            let files: [String]
            let items: [Pair]
        }
        let reply = try await bridge.call("sync.certs", as: Reply.self)
        var items = reply.items.map { Item.certificate(.init(name: nil, p12: $0.p12, profile: $0.profile, password: $0.password)) }
        var kinds: Set = [Item.Kind.certificate]
        if catalog.canSave {
            kinds.insert(.source)
            items += catalog.sources.map { .source(.init(url: $0.url, name: $0.name, identifier: $0.identifier, icon: $0.icon)) }
        }
        let files = Set(reply.files)
        return Snapshot(items, kinds: kinds) { id in
            // Both files are here, only the password is missing.
            Item.kind(of: id) == .certificate && Item.key(of: id).split(separator: "-").allSatisfy { files.contains(String($0)) }
        }
    }

    func apply(_ changes: [Change]) async -> [String] {
        var problems: [String] = []
        for change in changes {
            switch change {
            case .put(.source(let source)): catalog.put(source)
            case .put(.certificate(let certificate)):
                var parameters = ["p12": certificate.p12.base64EncodedString(), "profile": certificate.profile.base64EncodedString(),
                                  "password": certificate.password]
                parameters["name"] = certificate.name
                do { try await bridge.run("sync.put", parameters) } catch { problems.append("A certificate could not be added: \(error.localizedDescription)") }
            case .delete(let id):
                if Item.kind(of: id) == .source { catalog.remove(address: Item.key(of: id)) } else {
                    try? await bridge.run("certs.delete", ["id": Item.key(of: id)])  // fails if it is already gone
                }
            }
        }
        return problems
    }
}
