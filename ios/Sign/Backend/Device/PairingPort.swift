//
//  PairingPort.swift
//  Sign
//

import Foundation

/// iOS picks the port for paired computers when it starts, and announces it in the local network.
/// Other devices nearby do the same, so only trying tells which port belongs to this one.
@MainActor
final class PairingPort: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
	private static let _key = "sign.pairingPort"

	/// The one that worked the last time, and the one that is usual after a restart.
	static var likely: [UInt16] {
		[UserDefaults.standard.integer(forKey: _key), 49152].compactMap { UInt16(exactly: $0) }.filter { $0 > 0 }
	}

	static func remember(_ port: UInt16) { UserDefaults.standard.set(Int(port), forKey: _key) }

	private let _browser = NetServiceBrowser()
	private var _services: [NetService] = []

	/// All announced ports. The first time iOS asks for access to the local network, so then it needs more `seconds`.
	func find(within seconds: Int) async -> [UInt16] {
		_browser.delegate = self
		_browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
		defer {
			_browser.stop()
			_services.forEach { $0.stop() }
		}
		for _ in 0 ..< seconds * 10 where _services.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
		// For other devices, and to find out the ports.
		if !_services.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000_000) }
		return _services.compactMap { UInt16(exactly: $0.port) }.filter { $0 > 0 }
	}

	func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
		_services.append(service)
		service.delegate = self
		service.resolve(withTimeout: 5)
	}
}
