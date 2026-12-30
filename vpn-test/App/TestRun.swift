import SwiftUI

/// Runs all steps one after the other and keeps going where a later step still tells something.
@MainActor
final class TestRun: ObservableObject {
	enum State {
		case ok, failed, info
		var symbol: String {
			switch self {
			case .ok: "checkmark.circle.fill"
			case .failed: "xmark.circle.fill"
			case .info: "info.circle"
			}
		}
		var color: Color {
			switch self {
			case .ok: .green
			case .failed: .red
			case .info: .secondary
			}
		}
	}
	struct Line: Identifiable {
		let id = UUID()
		let state: State
		let text: String
	}

	@Published private(set) var lines: [Line] = []
	@Published private(set) var apps: [InstalledApp] = []
	@Published private(set) var isRunning = false
	@Published private(set) var hasPairing = Pairing.exists

	var report: String {
		lines.map { line in
			let mark = switch line.state { case .ok: "OK  "; case .failed: "FAIL"; case .info: "    " }
			return "\(mark) \(line.text)"
		}.joined(separator: "\n")
	}

	private func add(_ state: State, _ text: String) { lines.append(Line(state: state, text: text)) }

	func run() async {
		isRunning = true
		defer { isRunning = false }
		(lines, apps) = ([], [])
		let os = ProcessInfo.processInfo.operatingSystemVersion
		add(.info, "iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(Bundle.main.bundleIdentifier ?? "?")")

		let search = PairingPort()
		var ports = await search.find()
		add(ports.isEmpty ? .failed : .ok, ports.isEmpty
			? "No announced port found\(search.problem.map { " (\($0))" } ?? ""). Is access to the local network allowed?"
			: "Announced ports, also of other devices: \(ports.map(String.init).joined(separator: ", "))")
		if !ports.contains(PairingPort.usual) { ports.append(PairingPort.usual) }

		var routes = [Route.standard]
		if let nearby = Route.nearWiFi() { routes.append(nearby) } else { add(.info, "No Wi-Fi, so only the standard addresses are tested.") }
		for route in routes {
			if await attempt(route, ports) { break }
		}
	}

	/// Returns whether the test is over.
	private func attempt(_ route: Route, _ ports: [UInt16]) async -> Bool {
		add(.info, "Addresses: \(route.name) (\(route.own) → \(route.peer))")
		do {
			let started = Date()
			try await Tunnel.start(route)
			add(.ok, String(format: "The VPN of this app started after %.1f s.", Date().timeIntervalSince(started)))
		} catch {
			add(.failed, "The VPN did not start: \(describe(error))")
			await Tunnel.stop()
			return true  // other addresses do not help
		}

		var isDone = false
		var pairing: UInt16?
		for port in ports where pairing == nil {
			let problem = await DeviceLink.probe(route.peer, port: port)
			add(problem == nil ? .ok : .info, "Port \(port) (new pairing files): \(problem ?? "answers")")
			if problem == nil { pairing = port }
		}
		let lockdown = await DeviceLink.probe(route.peer, port: DeviceLink.lockdownPort)
		add(lockdown == nil ? .ok : .failed, "Port 62078 (old pairing files): \(lockdown ?? "answers")")

		if !Pairing.exists {
			add(.info, "Import a pairing file to read the list of apps.")
			isDone = pairing != nil
		} else {
			do {
				apps = try await DeviceLink.apps(at: route.peer, pairingPort: pairing)
				add(.ok, "Read \(apps.count) installed apps.")
				isDone = true
			} catch {
				add(.failed, "Could not read the apps: \(describe(error))")
			}
		}
		await Tunnel.stop()
		add(Tunnel.isStopped ? .ok : .failed, Tunnel.isStopped ? "The VPN is off again." : "The VPN is still on.")
		return isDone
	}

	private func describe(_ error: Error) -> String {
		let error = error as NSError
		return "\(error.localizedDescription) [\(error.domain) \(error.code)]"
	}

	/// The file can also be copied into the app from the Mac.
	func refresh() { hasPairing = Pairing.exists }

	func importPairing(_ file: URL) {
		lines = []
		do {
			try Pairing.save(from: file)
			add(.ok, "Imported the pairing file.")
			try? FileManager.default.removeItem(at: file)  // the copy from the file picker
		} catch {
			add(.failed, "Could not import the file: \(describe(error))")
		}
		hasPairing = Pairing.exists
	}

	func reset() async {
		(lines, apps) = ([], [])
		do {
			try Pairing.delete()
			try await Tunnel.remove()
			add(.ok, "Removed the pairing file and the VPN configuration.")
		} catch {
			add(.failed, describe(error))
		}
		hasPairing = Pairing.exists
	}
}
