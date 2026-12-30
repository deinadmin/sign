import Foundation
import IDevice

struct InstalledApp: Identifiable {
	let id, name, version: String
}

/// The file gives far-reaching access to this device, so it is not in a folder that other apps can open.
enum Pairing {
	static let url = URL.applicationSupportDirectory.appendingPathComponent("pairing.plist")
	static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

	static func save(from source: URL) throws {
		let isScoped = source.startAccessingSecurityScopedResource()
		defer { if isScoped { source.stopAccessingSecurityScopedResource() } }
		let data = try Data(contentsOf: source)
		guard isReadable(source) else { throw Failure("This is not a pairing file.") }
		try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
		try data.write(to: url, options: [.atomic, .completeFileProtection])
		var target = url, values = URLResourceValues()
		values.isExcludedFromBackup = true
		try target.setResourceValues(values)
	}

	private static func isReadable(_ url: URL) -> Bool {
		if let file = try? DeviceLink.remoteFile(url) {
			rp_pairing_file_free(file)
			return true
		}
		guard let file = try? DeviceLink.lockdownFile(url) else { return false }
		idevice_pairing_file_free(file)
		return true
	}

	static func delete() throws {
		if exists { try FileManager.default.removeItem(at: url) }
	}
}

/// Talks to the services of iOS that are meant for computers.
enum DeviceLink {
	static let lockdownPort: UInt16 = 62078

	// MARK: - Connection

	/// Returns why the port does not answer, or nil if it does.
	static func probe(_ host: String, port: UInt16) async -> String? {
		await Task.detached {
			let handle = socket(AF_INET, SOCK_STREAM, 0)
			guard handle >= 0 else { return "no socket" }
			defer { close(handle) }
			_ = fcntl(handle, F_SETFL, fcntl(handle, F_GETFL, 0) | O_NONBLOCK)
			let result = withAddress(host, port) { connect(handle, $0, $1) }
			if result == 0 { return nil }
			guard errno == EINPROGRESS else { return String(cString: strerror(errno)) }
			var waiting = pollfd(fd: handle, events: Int16(POLLOUT), revents: 0)
			guard poll(&waiting, 1, 4000) > 0 else { return "no answer" }
			var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
			getsockopt(handle, SOL_SOCKET, SO_ERROR, &error, &size)
			return error == 0 ? nil : String(cString: strerror(error))
		}.value
	}

	private static func withAddress<T>(_ host: String, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
		var address = sockaddr_in()
		address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
		address.sin_family = sa_family_t(AF_INET)
		address.sin_port = port.bigEndian
		inet_pton(AF_INET, host, &address.sin_addr)
		return withUnsafePointer(to: &address) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
		}
	}

	private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ step: String) throws {
		guard let error else { return }
		defer { idevice_error_free(error) }
		let message = error.pointee.message.map { String(cString: $0) } ?? "unknown error"
		throw Failure("\(step): \(message) (\(error.pointee.code))")
	}

	// MARK: - Pairing files

	/// The format since iOS 17.4.
	static func remoteFile(_ url: URL) throws -> OpaquePointer? {
		var file: OpaquePointer?
		try check(rp_pairing_file_read(url.path, &file), "Pairing file")
		return file
	}

	/// The format that Finder and Xcode use as well.
	static func lockdownFile(_ url: URL) throws -> OpaquePointer? {
		var file: OpaquePointer?
		try check(idevice_pairing_file_read(url.path, &file), "Pairing file")
		return file
	}

	// MARK: - Apps

	/// The library blocks and has no time limit of its own.
	static func apps(at host: String, pairingPort: UInt16?) async throws -> [InstalledApp] {
		try await withCheckedThrowingContinuation { done in
			let once = Once(done)
			DispatchQueue.global(qos: .userInitiated).async { once.finish(Result { try readApps(host, pairingPort) }) }
			DispatchQueue.global().asyncAfter(deadline: .now() + 30) { once.finish(.failure(Failure("No answer within 30 seconds."))) }
		}
	}

	private final class Once: @unchecked Sendable {
		private var done: CheckedContinuation<[InstalledApp], Error>?
		private let lock = NSLock()
		init(_ done: CheckedContinuation<[InstalledApp], Error>) { self.done = done }
		func finish(_ result: Result<[InstalledApp], Error>) {
			lock.lock()
			defer { lock.unlock() }
			done?.resume(with: result)
			done = nil
		}
	}

	private static func readApps(_ host: String, _ pairingPort: UInt16?) throws -> [InstalledApp] {
		var client: OpaquePointer?
		defer { if let client { installation_proxy_client_free(client) } }

		if let file = try? remoteFile(Pairing.url) {
			defer { rp_pairing_file_free(file) }
			guard let pairingPort else { throw Failure("No port for this pairing file answers.") }
			var adapter: OpaquePointer?, handshake: OpaquePointer?
			try check(withAddress(host, pairingPort) {
				tunnel_create_rppairing($0, $1, "Sign", file, nil, nil, &adapter, &handshake)
			}, "Connecting")
			// The adapter has to outlive the client, which is freed after the list was read.
			defer {
				if let opened = client { installation_proxy_client_free(opened); client = nil }
				rsd_handshake_free(handshake)
				adapter_free(adapter)
			}
			try check(installation_proxy_connect_rsd(adapter, handshake, &client), "App service")
			return try list(client)
		}

		let file = try lockdownFile(Pairing.url)  // the provider takes it over
		var provider: OpaquePointer?
		try check(withAddress(host, lockdownPort) { address, _ in idevice_tcp_provider_new(address, file, "Sign", &provider) }, "Connecting")
		defer { idevice_provider_free(provider) }
		try check(installation_proxy_connect(provider, &client), "App service")
		return try list(client)
	}

	private static func list(_ client: OpaquePointer?) throws -> [InstalledApp] {
		var result: UnsafeMutableRawPointer?, count = 0
		try check(installation_proxy_get_apps(client, "User", nil, 0, &result, &count), "List of apps")
		guard let result else { return [] }
		let items = result.bindMemory(to: plist_t?.self, capacity: count)
		defer { idevice_plist_array_free(items, UInt(count)) }
		return (0 ..< count).compactMap { index -> InstalledApp? in
			var xml: UnsafeMutablePointer<CChar>?, length: UInt32 = 0
			plist_to_xml(items[index], &xml, &length)
			guard let xml else { return nil }
			defer { plist_mem_free(xml) }
			let info = try? PropertyListSerialization.propertyList(from: Data(bytes: xml, count: Int(length)), format: nil) as? [String: Any]
			guard let info, let id = info["CFBundleIdentifier"] as? String else { return nil }
			let name = info["CFBundleDisplayName"] ?? info["CFBundleName"]
			let version = info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]
			return InstalledApp(id: id, name: name as? String ?? id, version: version as? String ?? "?")
		}
		.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}
}
