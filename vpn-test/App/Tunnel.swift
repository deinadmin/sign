import NetworkExtension

struct Failure: LocalizedError {
	let errorDescription: String?
	init(_ text: String) { errorDescription = text }
}

struct Route {
	let name, own, peer: String
	/// The same as in LocalDevVPN.
	static let standard = Route(name: "standard", own: "10.7.1.1", peer: "10.7.0.1")

	/// Newer versions of iOS may only accept addresses of the network the device is in.
	static func nearWiFi() -> Route? {
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0 else { return nil }
		defer { freeifaddrs(list) }
		for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
			guard let entry = item?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == AF_INET,
				String(cString: entry.ifa_name) == "en0" else { continue }
			let value = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
			let host = value & 0xff, base = value & ~0xff
			let (own, peer) = host < 252 ? (host + 1, host + 2) : (host - 1, host - 2)
			return Route(name: "near Wi-Fi", own: text(base | own), peer: text(base | peer))
		}
		return nil
	}

	private static func text(_ value: UInt32) -> String {
		[24, 16, 8, 0].map { String(value >> UInt32($0) & 0xff) }.joined(separator: ".")
	}
}

/// Turns the VPN extension of this app on and off.
@MainActor
enum Tunnel {
	private static var manager: NETunnelProviderManager?

	static var isStopped: Bool {
		guard let status = manager?.connection.status else { return true }
		return status == .disconnected || status == .invalid
	}

	static func start(_ route: Route) async throws {
		let manager = try await NETunnelProviderManager.loadAllFromPreferences().first ?? NETunnelProviderManager()
		let configuration = NETunnelProviderProtocol()
		configuration.providerBundleIdentifier = Bundle.main.bundleIdentifier! + ".tunnel"
		configuration.serverAddress = "This device"
		configuration.providerConfiguration = ["own": route.own, "peer": route.peer]
		manager.protocolConfiguration = configuration
		manager.localizedDescription = "VPN Test"
		manager.isEnabled = true
		try await manager.saveToPreferences()  // iOS asks the first time
		try await manager.loadFromPreferences()  // otherwise a new configuration cannot be started
		self.manager = manager

		try manager.connection.startVPNTunnel(options: ["own": route.own as NSString, "peer": route.peer as NSString])
		var wasActive = false
		for _ in 0 ..< 150 {
			switch manager.connection.status {
			case .connected: return
			case .connecting, .reasserting: wasActive = true
			case .disconnected, .invalid:
				if wasActive { throw await reason(manager.connection) }
			default: break
			}
			try await Task.sleep(for: .milliseconds(100))
		}
		throw wasActive ? Failure("It did not connect within 15 seconds.") : await reason(manager.connection)
	}

	private static func reason(_ connection: NEVPNConnection) async -> Error {
		await withCheckedContinuation { done in
			connection.fetchLastDisconnectError { done.resume(returning: $0 ?? Failure("iOS stopped it without a reason.")) }
		}
	}

	static func stop() async {
		guard let connection = manager?.connection else { return }
		connection.stopVPNTunnel()
		for _ in 0 ..< 50 where !isStopped { try? await Task.sleep(for: .milliseconds(100)) }
	}

	static func remove() async throws {
		await stop()
		for manager in try await NETunnelProviderManager.loadAllFromPreferences() { try await manager.removeFromPreferences() }
		manager = nil
	}
}
