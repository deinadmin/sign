import Foundation

/// What the app runs on: its bundled Python core and tools, and what the Mac provides.
nonisolated enum Runtime {
    /// The folder with `signcli/`. `make mac-dev` points SIGN_CORE at the project,
    /// so that changes in the Python code need no build.
    static let core = developmentCore ?? Bundle.main.resourceURL!
    static let developmentCore = ProcessInfo.processInfo.environment["SIGN_CORE"].map { URL(filePath: $0) }
    static let helpers = Bundle.main.bundleURL.appending(path: "Contents/Helpers")
    static let home = FileManager.default.homeDirectoryForCurrentUser

    // MARK: Library folder

    /// The library in its default place.
    static let support = home.appending(path: "Library/Application Support/Sign", directoryHint: .isDirectory)
    /// Holds the path of another library folder. `signcli/paths.py` reads it too, for the `sign` command.
    private static let location = support.appending(path: "location")

    static var library: URL {
        let path = (try? String(contentsOf: location, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.flatMap { $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory) } ?? support
    }

    static func setLibrary(_ url: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: support, withIntermediateDirectories: true)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for name in ["certs", "tweaks", "signed"] {
            let folder = url.appending(path: name)
            if !files.fileExists(atPath: folder.path) {
                try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                          attributes: name == "certs" ? [.posixPermissions: 0o700] : nil)
            }
        }
        try (url.path + "\n").write(to: location, atomically: true, encoding: .utf8)
    }

    /// False while a chosen folder is missing, for example on a disconnected drive.
    static var libraryIsReachable: Bool { library.path == support.path || library.isFolder }

    // MARK: Tools of the Mac

    /// Python 3.9 or newer, and its version.
    static func python() async -> (path: String, version: String)? {
        let candidates = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                          "/Library/Frameworks/Python.framework/Versions/Current/bin/python3"]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            // Without the developer tools, Apple's python3 only opens an install dialog.
            if path == "/usr/bin/python3", await developerFolder() == nil { continue }
            let check = "import sys; print('%d.%d.%d' % sys.version_info[:3]); sys.exit(sys.version_info < (3, 9))"
            if let version = await run(path, ["-I", "-c", check]) { return (path, version) }
        }
        return nil
    }

    /// The developer folder that contains `devicectl`, which installs apps over USB and Wi‑Fi.
    static func xcode() async -> String? {
        if let folder = await developerFolder(), await run("/usr/bin/xcrun", ["--find", "devicectl"]) != nil { return folder }
        let xcode = "/Applications/Xcode.app/Contents/Developer"  // installed, but not selected
        return FileManager.default.isExecutableFile(atPath: xcode + "/usr/bin/devicectl") ? xcode : nil
    }

    private static func developerFolder() async -> String? { await run("/usr/bin/xcode-select", ["-p"]) }

    /// Runs a short command. Returns its output, or nil if it failed or took too long.
    @concurrent static func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil) async -> String? {
        // A file, not a pipe: background jobs of a login shell could keep a pipe open forever.
        let output = FileManager.default.temporaryDirectory.appending(path: "sign-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: output.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: output) else { return nil }
        defer { try? FileManager.default.removeItem(at: output) }
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        if let environment { process.environment = environment }
        let (ended, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }
        guard (try? process.run()) != nil else { return nil }
        let pid = process.processIdentifier
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            kill(pid, SIGKILL)
        }
        for await _ in ended {}
        timeout.cancel()
        guard !process.isRunning, process.terminationStatus == 0 else { return nil }
        return (try? String(contentsOf: output, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The `sign` command: a link to the launcher inside the app.
nonisolated enum Command {
    enum State: Equatable {
        case missing, installed
        case other(URL)  // a link to another copy, for example the project folder
        case blocked     // a file that is not ours
    }

    private static let folder = Runtime.home.appending(path: ".local/bin")
    private static let link = folder.appending(path: "sign")
    private static let launcher = Runtime.core.appending(path: "bin/sign")

    static var state: State {
        guard let type = try? FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType else { return .missing }
        guard type == .typeSymbolicLink else { return .blocked }
        let target = link.resolvingSymlinksInPath()
        return target == launcher.resolvingSymlinksInPath() ? .installed : .other(target)
    }

    /// The folder of a `sign` that was set up with install.sh, together with its certificates and apps.
    static var project: URL? {
        guard case .other(let target) = state else { return nil }
        let root = target.deletingLastPathComponent().deletingLastPathComponent()
        return !root.path.contains(".app/") && root.appending(path: "signcli/paths.py").exists ? root : nil
    }

    /// The link breaks when the app is moved, so the app has to be in its final place first.
    static var isPossible: Bool {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        let own = Runtime.home.appending(path: "Applications").resolvingSymlinksInPath().path
        return Runtime.developmentCore != nil || [own, "/Applications"].contains { folder == $0 || folder.hasPrefix($0 + "/") }
    }

    static func install() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appending(path: ".sign-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: new, withDestinationURL: launcher)
        guard state != .blocked, rename(new.path, link.path) == 0 else {
            try? FileManager.default.removeItem(at: new)
            throw BridgeError(message: "~/.local/bin/sign is a file of another program. Remove it first.")
        }
    }

    // MARK: PATH

    static let exportLine = "export PATH=\"$HOME/.local/bin:$PATH\""
    private static let shell = getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"

    /// The file where a new Terminal window looks for its PATH. Nil for shells with another syntax.
    static var profile: URL? {
        switch (shell as NSString).lastPathComponent {
        case "zsh": Runtime.home.appending(path: ".zprofile")
        case "bash": Runtime.home.appending(path: ".bash_profile")
        default: nil
        }
    }

    /// Asks a new login shell, as only the user's own files know the answer.
    static func isOnPath() async -> Bool {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOME"] = Runtime.home.path
        let output = await Runtime.run(shell, ["-ilc", "echo; echo \"PATH:$PATH\""], environment: environment)
        return output?.split(whereSeparator: { ": \n".contains($0) }).contains { $0 == folder.path } ?? false
    }

    static func addToPath() throws {
        guard let profile else { return }
        if !profile.exists { try Data().write(to: profile) }
        let file = try FileHandle(forWritingTo: profile)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data("\n# Added by Sign\n\(exportLine)\n".utf8))
    }
}

nonisolated extension URL {
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var isFolder: Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }
    /// "~/Documents/Sign"
    var short: String {
        let home = Runtime.home.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
