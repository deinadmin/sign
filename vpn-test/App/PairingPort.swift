import Foundation

/// iOS picks the port for paired computers when it starts, and announces it in the local network.
/// Other devices nearby do the same, so only the caller can tell which port belongs to this one.
@MainActor
final class PairingPort: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
	/// The one that is usual after a restart.
	static let usual: UInt16 = 49152

	private let browser = NetServiceBrowser()
	private var services: [NetService] = []
	private(set) var problem: String?

	/// All announced ports. The first time, iOS asks for access to the local network, which takes longer.
	func find() async -> [UInt16] {
		browser.delegate = self
		browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
		defer {
			browser.stop()
			services.forEach { $0.stop() }
		}
		for _ in 0 ..< 100 {
			try? await Task.sleep(for: .milliseconds(100))
			if !services.isEmpty { break }
		}
		try? await Task.sleep(for: .seconds(2))  // for other devices, and to resolve them
		var ports: [UInt16] = []
		for service in services where service.port > 0 {
			let port = UInt16(truncatingIfNeeded: service.port)
			if !ports.contains(port) { ports.append(port) }
		}
		return ports
	}

	func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
		services.append(service)
		service.delegate = self
		service.resolve(withTimeout: 5)
	}

	func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
		problem = errorDict.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
	}
}
