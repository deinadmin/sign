import AltSourceKit
import Foundation
import Observation
import SignSync
import SwiftUI

/// The apps on the paired devices: what is installed, what was deleted, and what has an update.
///
/// The iPhone notices by itself when an app is deleted, but only for some of them. This Mac sees all apps
/// while a device is in reach, and tells the iPhone through sync.
@Observable
final class Inventory {
    /// What was on a device the last time.
    struct Reading: Codable {
        /// When it started. What was installed later is not in it.
        let date: Date
        /// The apps worth showing: the ones that are not from the App Store.
        var apps: [Installation]
        /// The IDs of all apps.
        let present: Set<String>
        /// The build number of Sign on the device. Nil if it is not there, or if an older version of this app looked.
        var sign: String?
    }

    /// The iPhone app that comes with this Mac app.
    struct Companion: Decodable {
        let version, build: String
        let icon: Data?
    }

    struct Row: Identifiable {
        let app: Installation
        let match: UpdateIndex.Match?
        /// The name of the source.
        let source: String?
        var hasUpdate: Bool { match?.isNewer == true && app.choice != "" }
        var id: String { app.id }
        /// A lazy stack keeps the old content of a row that moves to another section, so there it is another row.
        var place: String { "\(hasUpdate) \(id)" }
    }

    /// An update that is on its way.
    enum Job {
        case downloading(URL?), signing, installing
        /// Installed, but not in the list yet.
        case finishing
        case failed(String)
    }

    private struct Saved: Codable {
        var readings: [Device.ID: Reading] = [:]
        /// Sources for updates that were chosen on this Mac, by "UDID bundle ID". Empty for none.
        var choices: [String: String] = [:]
    }

    private(set) var companion: Companion?
    private(set) var reading: Set<Device.ID> = []
    /// Why the last look at a device did not work.
    private(set) var problems: [Device.ID: String] = [:]
    /// By "UDID bundle ID", the same as in `signcli/bridge.py`.
    private(set) var jobs: [String: Job] = [:]
    private var saved = Saved()
    /// Each on its own, so that one that cannot be read anymore does not take the others along.
    @ObservationIgnored private var recipes: [String: Data] = [:]
    @ObservationIgnored private var index: (revision: Int, ids: Set<String>, index: UpdateIndex)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private unowned let store: Store

    private static let file = Runtime.support.appending(path: "devices.json")
    private static let recipeFile = Runtime.support.appending(path: "recipes.json")
    private static let sign = "local.sign.ios"

    init(_ store: Store) {
        self.store = store
        if let saved = Self.load(Saved.self, Self.file) { self.saved = saved }
        if let recipes = Self.load([String: Data].self, Self.recipeFile) { self.recipes = recipes }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ file: URL) -> T? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save(_ value: some Encodable, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: Runtime.support, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
        } catch { store.error = error.localizedDescription }
    }

    // MARK: Looking at the devices

    /// Looks now and then, also while the window is closed.
    func start() {
        jobs = [:]  // the core was started again
        timer?.cancel()
        timer = Task { [weak self] in
            if let self { companion = try? await store.bridge.call("companion.info", as: Companion?.self) }
            while !Task.isCancelled {
                await self?.readAll(olderThan: 600)
                let pause = Duration.seconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 3600 : 900)
                try? await Task.sleep(for: pause, tolerance: pause / 4, clock: .continuous)
            }
        }
    }

    private func readAll(olderThan age: TimeInterval) async {
        for udid in store.sync.phones.compactMap(\.udid) {
            // The list of devices is only up to date while the window is open.
            if store.windowIsOpen, store.devicesLoaded, store.devices.first(where: { $0.id == udid })?.online != true { continue }
            await read(udid, olderThan: age)
        }
    }

    /// These devices are in reach now.
    func appeared(_ devices: Set<Device.ID>) {
        for udid in store.sync.phones.compactMap(\.udid) where devices.contains(udid) {
            Task { await read(udid, olderThan: 900) }
        }
    }

    /// Looks again where an installation is done.
    func installed(_ before: [Device.ID: InstallState], _ now: [Device.ID: InstallState]) {
        for (udid, state) in now where state.state == "done" && before[udid]?.state == "running" { readSoon(udid) }
    }

    private func readSoon(_ udid: Device.ID) {
        guard store.sync.phones.contains(where: { $0.udid == udid }) else { return }
        Task {
            try? await Task.sleep(for: .seconds(3))
            while reading.contains(udid) { try? await Task.sleep(for: .seconds(1)) }  // that one started too early
            await read(udid)
        }
    }

    /// Some device loaded the app with the QR code, and installs it now.
    func linkUsed() {
        Task {
            try? await Task.sleep(for: .seconds(45))
            await readAll(olderThan: 30)
        }
    }

    func date(of udid: Device.ID?) -> Date? { udid.flatMap { saved.readings[$0]?.date } }

    func read(_ udid: Device.ID, olderThan age: TimeInterval = 0) async {
        guard store.canInstallDirectly, store.bridge.isRunning, !reading.contains(udid),
              -(saved.readings[udid]?.date.timeIntervalSinceNow ?? -.infinity) >= age else { return }
        struct Reply: Decodable {
            struct App: Decodable { let id, name, version, build: String; let developer: Bool }
            let items: [App]
        }
        reading.insert(udid)
        defer { reading.remove(udid) }
        // The library tells where the apps come from. It is still loading right after the start.
        for _ in 0..<50 where !store.appsLoaded { try? await Task.sleep(for: .milliseconds(200)) }
        let start = Date.now
        do {
            let items = try await store.bridge.call("device.apps", ["udid": udid], as: Reply.self).items
            let listed = Dictionary((phone(udid)?.installed ?? []).map { ($0.id, $0) }) { first, _ in first }
            let last = Dictionary((saved.readings[udid]?.apps ?? []).map { ($0.id, $0) }) { first, _ in first }
            var apps: [Installation] = []
            for item in items where item.id != Self.sign {
                let signed = store.signedApps.filter { $0.bundleID == item.id && $0.version == item.version }.max { $0.date ?? 0 < $1.date ?? 0 }
                let old = [listed[item.id], last[item.id]].compactMap { $0 }
                guard item.developer || signed != nil || !old.isEmpty else { continue }
                let same = old.first { $0.version == item.version }
                var mark = same?.mark ?? old.first?.mark ?? AppMark()
                if same == nil { mark.version = nil }  // that was of another version
                // The app in the library knows best, unless the iPhone signed the same version again.
                if let new = signed?.mark, listed[item.id]?.version != item.version || mark.source == nil { mark = new }
                apps.append(Installation(id: item.id, name: item.name, version: item.version, date: same?.date ?? start, mark: mark))
            }
            withAnimation(.smooth) {
                saved.readings[udid] = Reading(date: start, apps: apps.sorted { $0.id < $1.id }, present: Set(items.map(\.id)),
                                               sign: items.first { $0.id == Self.sign }?.build)
                problems[udid] = nil
            }
            save(saved, to: Self.file)
            store.sync.devicesChanged()
        } catch { problems[udid] = error.localizedDescription }
    }

    private func phone(_ udid: Device.ID) -> SyncCenter.Phone? { store.sync.phones.first { $0.udid == udid } }

    /// For sync.
    func sighting(of phone: SyncCenter.Phone) -> Sighting? {
        guard let reading = phone.udid.flatMap({ saved.readings[$0] }) else { return nil }
        return Sighting(date: reading.date, apps: reading.apps, present: reading.present, listed: phone.installed ?? [])
    }

    // MARK: Apps and updates

    /// What this Mac saw, and what the iPhone installed since then.
    private func apps(on entry: DeviceEntry) -> [Installation] {
        let listed = entry.phone?.installed ?? []
        guard let udid = entry.udid else { return listed }
        var apps = listed
        if let reading = saved.readings[udid] {
            let newer = listed.filter { $0.date > reading.date }
            let ids = Set(newer.map(\.id))
            apps = newer + reading.apps.filter { !ids.contains($0.id) }.map { app in
                var app = app
                app.choice = listed.first { $0.id == app.id }?.choice
                return app
            }
        }
        return apps.map { app in
            var app = app
            app.choice = saved.choices["\(udid) \(app.id)"] ?? app.choice
            return app
        }
    }

    /// The bundle ID in the store. The protection against PPQ adds something to it.
    private func originalID(_ app: Installation) -> String { app.mark.id ?? originalID(app.id) }

    private func originalID(_ id: String) -> String {
        let suffix = "." + store.defaults.ppqSuffix
        return suffix.count > 1 && id.hasSuffix(suffix) ? String(id.dropLast(suffix.count)) : id
    }

    /// Sources can have thousands of apps, so this is only done again when something changed.
    private func updates(for ids: Set<String>) -> UpdateIndex {
        let revision = store.catalog.revision
        if let index, index.revision == revision, index.ids.isSuperset(of: ids) { return index.index }
        let all = ids.union(index?.ids ?? [])
        let new = UpdateIndex(store.catalog.repositories, ids: all)
        index = (revision, all, new)
        return new
    }

    /// The ones with updates first.
    func rows(on entry: DeviceEntry) -> [Row] {
        let apps = apps(on: entry), index = updates(for: Set(apps.map(originalID)))
        return apps.map { app in
            let source = app.choice?.isEmpty == false ? app.choice : app.mark.source
            let match = index.find(originalID(app), name: app.mark.name, version: app.mark.version ?? app.version, source: source)
            return Row(app: app, match: match, source: match.map { name(of: $0.source) })
        }
        .sorted { a, b in
            a.hasUpdate != b.hasUpdate ? a.hasUpdate : a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
        }
    }

    func updates(on entry: DeviceEntry) -> Int {
        entry.phone == nil ? 0 : rows(on: entry).count(where: \.hasUpdate) + (signIsOld(on: entry) ? 1 : 0)
    }

    /// Whether this Mac comes with a newer version of Sign than the one on the device.
    func signIsOld(on entry: DeviceEntry) -> Bool {
        guard entry.phone != nil, let new = companion?.build, let old = entry.udid.flatMap({ saved.readings[$0]?.sign }) else { return false }
        return old.compare(new, options: .numeric) == .orderedAscending
    }

    private func name(of source: URL) -> String { store.catalog.sources.first { $0.url == source }?.title ?? source.host() ?? "" }

    func sources(of app: Installation) -> [(id: String, name: String)] {
        let id = originalID(app)
        return updates(for: [id]).sources(of: id).map { ($0.sourceID, name(of: $0)) }
    }

    func choose(_ source: String, for app: Installation, on udid: Device.ID) {
        withAnimation(.smooth) { saved.choices["\(udid) \(app.id)"] = source }
        save(saved, to: Self.file)
    }

    /// Of the signed app in the library.
    func icon(of app: Installation) -> NSImage? { store.signedApps.first { $0.bundleID == app.id }?.image }

    // MARK: Signing

    func remember(_ draft: Draft) {
        guard draft.options.needsCertificate, let recipe = try? JSONEncoder().encode(Recipe(draft)) else { return }
        recipes[draft.bundleID.trimmed] = recipe
        save(recipes, to: Self.recipeFile)
    }

    func recipe(for id: String) -> Recipe? { recipes[id].flatMap { try? JSONDecoder().decode(Recipe.self, from: $0) } }

    /// For `ipa.Options` in Python, with what the signed app says about itself.
    func options(for draft: Draft) -> [String: Any] {
        let app = draft.app
        var mark = store.catalog.mark(of: app.path) ?? app.mark ?? AppMark()
        mark.id = mark.id ?? originalID(app.bundleID)
        mark.version = mark.version ?? app.version
        mark.slot = slot(for: draft.bundleID.trimmed)
        var options = draft.parameters
        options["mark"] = (try? JSONEncoder().encode(mark)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return options
    }

    /// The number of the URL scheme. An app keeps the one it has.
    private func slot(for id: String) -> Int? {
        let known = saved.readings.values.flatMap(\.apps) + store.sync.phones.flatMap { $0.installed ?? [] }
        let slots = known.compactMap { app in app.mark.slot.map { (id: app.id, slot: $0) } }
            + store.signedApps.compactMap { app in app.mark?.slot.map { (id: app.bundleID, slot: $0) } }
        return slots.first { $0.id == id && Slots.all.contains($0.slot) }?.slot ?? Slots.free(Set(slots.map(\.slot)), for: .mac)
    }

    /// Downloads the new version, signs it like the old one and installs it. If something is unclear, the options open instead.
    func update(_ row: Row, on entry: DeviceEntry) {
        guard let match = row.match, let udid = entry.udid else { return }
        let key = "\(udid) \(row.id)"
        switch jobs[key] {
        case nil, .failed: break
        default: return
        }
        jobs[key] = .downloading(match.app.downloadURL(of: nil))
        Task {
            let catalog = store.catalog
            catalog.findDownloads()
            let isNew = match.app.origin(of: nil).flatMap { catalog.files[$0] } == nil
            guard let file = await catalog.fetch(match.app) else { return jobs[key] = nil }
            let recipe = recipe(for: row.id)
            guard let identity = identity(for: row.app, on: udid) else {
                jobs[key] = nil
                return store.openIPA(file, updating: row.app, note: "No usable certificate of the same team includes this device. With another one iOS will probably refuse the update. If you delete the app first, its data is lost.")
            }
            guard let recipe else {
                jobs[key] = nil
                return store.openIPA(file, updating: row.app, note: "This Mac does not know how the installed app was signed. Check the tweaks and options.")
            }
            guard Set(recipe.tweaks).isSubset(of: store.tweaks.map(\.path)) else {
                jobs[key] = nil
                return store.openIPA(file, updating: row.app, note: "A tweak from the last time is missing. Check the tweaks.")
            }
            jobs[key] = .signing
            do {
                let app = try await store.bridge.call("ipa.open", ["path": file.path], as: AppInfo.self)
                let draft = store.newDraft(app, updating: row.app)
                if let problem = draft.problem { throw BridgeError(message: problem) }
                // Nobody asked for the file.
                let options = options(for: draft).merging(["remove_original": isNew]) { $1 }
                try await store.bridge.run("update.install", ["path": file.path, "options": options, "identity": identity.id, "udid": udid])
            } catch { withAnimation(.smooth) { jobs[key] = .failed(error.localizedDescription) } }
            try? await store.loadApps()
        }
    }

    /// iOS only replaces an app with one from the same team.
    private func identity(for app: Installation, on udid: Device.ID) -> Identity? {
        ([store.identity].compactMap { $0 } + store.identities).first { identity in
            identity.problem == nil && store.trust[identity.id] != .revoked && store.trust[identity.id] != .expired
                && (identity.allDevices || identity.devices.contains(udid))
                && (app.mark.team == nil || app.mark.team == identity.teamID)
                && (identity.bundleID == nil || identity.bundleID == app.id)
        }
    }

    /// How the installations of updates are going.
    func handle(_ states: [String: InstallState]) {
        for (key, state) in states {
            switch (jobs[key], state.state) {
            case (.signing, "running"): withAnimation(.smooth) { jobs[key] = .installing }
            case (.signing, "done"), (.installing, "done"):
                jobs[key] = .finishing
                finish(key)
            case (.signing, "failed"), (.installing, "failed"): withAnimation(.smooth) { jobs[key] = .failed(state.detail) }
            default: break  // from before
            }
        }
    }

    private func finish(_ key: String) {
        let udid = String(key.prefix { $0 != " " })
        Task {
            try? await Task.sleep(for: .seconds(2))
            while reading.contains(udid) { try? await Task.sleep(for: .seconds(1)) }
            await read(udid)
            withAnimation(.smooth) { jobs[key] = nil }  // only now the new version is in the list
        }
    }
}
