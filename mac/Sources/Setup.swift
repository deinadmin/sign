import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The setup assistant: on first start, from the menu, and when something the app needs is gone.
@Observable
final class Setup {
    enum Step: Int, CaseIterable { case welcome, tools, library, certificate, extras, ready }

    enum Check: Equatable {
        case checking, missing
        case waiting  // for an installer the user has to confirm
        case ready(String)

        var isReady: Bool { if case .ready = self { true } else { false } }
    }

    /// Where the library should be.
    enum Place: Equatable {
        case keep(URL), copy(URL), mac, folder(URL)
    }

    struct Contents: Decodable {
        let certificates, tweaks, apps: Int

        var text: String {
            let parts = [(certificates, "certificate"), (tweaks, "tweak"), (apps, "app")].filter { $0.0 > 0 }
            return parts.map { "\($0) \($1)\($0 == 1 ? "" : "s")" }.joined(separator: ", ")
        }
    }

    private(set) var step: Step
    private(set) var busy = false
    /// Opened from the menu while everything works.
    let canClose: Bool
    var problem: String?

    private(set) var python = Check.checking
    private(set) var engine = Check.checking
    private(set) var tunnel = Check.checking
    private(set) var xcode = Check.checking

    let existing: URL?
    private(set) var contents: Contents?
    var place: Place

    private(set) var command = Command.state
    private(set) var onPath: Bool?
    private(set) var opensApps = false

    @ObservationIgnored private unowned let store: Store
    private static let appType = UTType("com.apple.itunes.ipa")

    init(_ store: Store, at step: Step = .welcome) {
        self.store = store
        self.step = step
        canClose = step == .welcome && UserDefaults.standard.bool(forKey: "setupDone")
        let current = Runtime.library
        existing = current.path != Runtime.support.path ? current : UserDefaults.standard.bool(forKey: "setupDone") ? nil : Command.project
        place = existing.map { $0.exists ? .keep($0) : .mac } ?? .mac
    }

    // MARK: Steps

    var canContinue: Bool {
        switch step {
        case .tools: python.isReady && engine.isReady
        default: !busy
        }
    }

    func back() {
        guard !busy, let previous = Step(rawValue: step.rawValue - 1) else { return }
        go(previous)
    }

    func next() {
        guard canContinue, !busy else { return }
        switch step {
        case .tools:
            work {
                try await self.store.openService()
                self.go(.library)
                if let existing = self.existing, existing.exists {
                    let found = try await self.store.inspect(existing)
                    withAnimation(.smooth) { self.contents = found }
                }
            }
        case .library:
            work { try await self.applyPlace(); self.go(.certificate) }
        case .ready:
            store.finishSetup()
        default:
            if let next = Step(rawValue: step.rawValue + 1) { go(next) }
        }
    }

    private func go(_ step: Step) {
        problem = nil
        withAnimation(.smooth) { self.step = step }
    }

    private func work(_ action: @escaping () async throws -> Void) {
        problem = nil
        withAnimation(.smooth) { busy = true }
        Task {
            do { try await action() } catch { withAnimation(.smooth) { problem = error.localizedDescription } }
            withAnimation(.smooth) { busy = false }
        }
    }

    // MARK: Tools

    func checkTools() async {
        async let python = Runtime.python()
        async let engine = Runtime.run(Runtime.helpers.appending(path: "zsign").path, ["-v"])
        async let tunnel = Runtime.run(Runtime.helpers.appending(path: "cloudflared").path, ["--version"])
        async let xcode = Runtime.xcode()
        update(\.python, await python.map { "Python \($0.version)" })
        update(\.engine, await engine == nil ? nil : "Included")
        update(\.tunnel, await tunnel == nil ? nil : "Included")
        update(\.xcode, await xcode == nil ? nil : "Installed")
    }

    private func update(_ check: ReferenceWritableKeyPath<Setup, Check>, _ found: String?) {
        let new = found.map(Check.ready) ?? (self[keyPath: check] == .waiting ? .waiting : .missing)
        if self[keyPath: check] != new { withAnimation(.smooth) { self[keyPath: check] = new } }
    }

    /// Opens Apple's installer. `checkTools` notices when it is done.
    func installPython() {
        Task { _ = await Runtime.run("/usr/bin/xcode-select", ["--install"]) }
        withAnimation(.smooth) { python = .waiting }
    }

    func getXcode() { NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/id497799835")!) }

    // MARK: Library

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.prompt = "Use Folder"
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Certificates are searched everywhere in the library, so it needs a folder of its own.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }) ?? []
        let fits = names.isEmpty || names.contains("certs") || names.contains("signed")
        withAnimation(.smooth) { place = .folder(fits ? url : url.appending(path: "Sign", directoryHint: .isDirectory)) }
    }

    private func applyPlace() async throws {
        let before = Runtime.library
        let (target, source): (URL, URL?) = switch place {
        case .keep(let url), .folder(let url): (url, nil)
        case .copy(let url): (Runtime.support, url)
        case .mac: (Runtime.support, nil)
        }
        do {
            try Runtime.setLibrary(target)
            try await store.openService()
            if let source { try await store.adopt(source) }
        } catch {
            if before.exists { try? Runtime.setLibrary(before); try? await store.openService() }
            throw error
        }
    }

    // MARK: Extras

    func checkExtras() async {
        command = Command.state
        opensApps = Self.appType.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }?.standardizedFileURL
            == Bundle.main.bundleURL.standardizedFileURL
        let found = await Command.isOnPath()
        withAnimation(.smooth) { onPath = found }
    }

    func installCommand() { extra { try Command.install() } }
    func addToPath() { extra { try Command.addToPath() } }

    func openApps() {
        guard let type = Self.appType else { return }
        extra { try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) }
    }

    private func extra(_ action: @escaping () async throws -> Void) {
        work {
            try await action()
            withAnimation(.smooth) { self.command = Command.state }
            await self.checkExtras()
        }
    }
}
