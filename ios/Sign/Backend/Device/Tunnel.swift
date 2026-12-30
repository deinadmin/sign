//
//  Tunnel.swift
//  Sign
//

import NetworkExtension

/// Turns the VPN of Sign on and off. It ends on this device: iOS sees connections through it as if they came from a computer.
///
/// The idea and the addresses come from LocalDevVPN (StosVPN) by the SideStore Team.
@MainActor
enum Tunnel {
	static let own = "10.7.1.1", peer = "10.7.0.1"

	private static var _manager: NETunnelProviderManager?

	/// The bundle ID of the extension. Nil if Sign was signed without extensions or without the permission for a VPN.
	static let id: String? = {
		guard
			let folder = Bundle.main.builtInPlugInsURL,
			let id = Bundle(url: folder.appendingPathComponent("Tunnel.appex"))?.bundleIdentifier,
			let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
			let kinds = CertificateReader(profile).decoded?.Entitlements?["com.apple.developer.networking.networkextension"]?.value,
			(kinds as? [Any])?.contains(where: { "\($0)" == "packet-tunnel-provider" }) == true
		else {
			return nil
		}
		return id
	}()

	static var isRunning: Bool {
		guard let status = _manager?.connection.status else { return false }
		return status != .disconnected && status != .invalid
	}

	/// Finds the VPN of an earlier start. iOS does not ask anything for this.
	static func load() async {
		guard id != nil, _manager == nil else { return }
		_manager = try? await NETunnelProviderManager.loadAllFromPreferences().first
	}

	/// iOS asks the first time.
	static func start() async throws {
		guard let id else { throw DeviceAccess.Problem.noVPN }
		await load()
		let manager = _manager ?? NETunnelProviderManager()
		if !manager.isEnabled || (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier != id {
			let configuration = NETunnelProviderProtocol()
			configuration.providerBundleIdentifier = id
			configuration.serverAddress = .localized("This device")
			configuration.providerConfiguration = ["own": own, "peer": peer]
			manager.protocolConfiguration = configuration
			manager.localizedDescription = Bundle.main.name
			manager.isEnabled = true
			do { try await manager.saveToPreferences() } catch { throw DeviceAccess.Problem.vpnDenied }
			// Otherwise a new one cannot be started.
			try await manager.loadFromPreferences()
			_manager = manager
		}

		if manager.connection.status != .connected {
			try manager.connection.startVPNTunnel(options: ["own": own as NSString, "peer": peer as NSString])
		}
		var wasActive = false
		for _ in 0 ..< 150 {
			switch manager.connection.status {
			case .connected: return
			case .connecting, .reasserting: wasActive = true
			case .disconnected, .invalid: if wasActive { throw await _reason(manager.connection) }
			default: break
			}
			try? await Task.sleep(nanoseconds: 100_000_000)
		}
		throw await _reason(manager.connection)
	}

	private static func _reason(_ connection: NEVPNConnection) async -> Error {
		await withCheckedContinuation { done in
			connection.fetchLastDisconnectError { done.resume(returning: $0 ?? DeviceAccess.Problem.vpnFailed) }
		}
	}

	static func stop() async {
		guard isRunning, let connection = _manager?.connection else { return }
		connection.stopVPNTunnel()
		for _ in 0 ..< 50 where isRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
	}

	/// Removes it from the settings of iOS.
	static func remove() async {
		await load()
		await stop()
		try? await _manager?.removeFromPreferences()
		_manager = nil
	}

	// MARK: - Network

	/// The IPv4 addresses of all interfaces whose name starts like this.
	private static func _addresses(of prefix: String) -> [String] {
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0 else { return [] }
		defer { freeifaddrs(list) }
		return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { item in
			guard
				let entry = item?.pointee,
				let address = entry.ifa_addr, address.pointee.sa_family == AF_INET,
				String(cString: entry.ifa_name).hasPrefix(prefix)
			else {
				return nil
			}
			var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
			address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
				var value = $0.pointee.sin_addr
				_ = inet_ntop(AF_INET, &value, &text, socklen_t(INET_ADDRSTRLEN))
			}
			return String(cString: text)
		}
	}

	/// Whether this device is in a Wi‑Fi network. Without one, iOS does not accept connections through the VPN.
	static var hasWiFi: Bool { !_addresses(of: "en0").isEmpty }

	/// LocalDevVPN is on, or something else that does the same. iOS has tunnels of its own, so only the address tells.
	static var hasOtherLoopback: Bool { !isRunning && _addresses(of: "utun").contains { $0.hasPrefix("10.7.") } }
}
