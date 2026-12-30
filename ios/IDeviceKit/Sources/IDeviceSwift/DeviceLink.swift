//
//  DeviceLink.swift
//  IDeviceKit
//

import Foundation
import IDevice

public struct DeviceError: LocalizedError {
	public let errorDescription: String?
	public init(_ text: String) { errorDescription = text }
}

/// Something that runs on a `DeviceLink`. The library blocks and knows no time limits, so this keeps the time.
public final class DeviceJob: @unchecked Sendable {
	private let _lock = NSLock()
	private var _deadline = Date.distantFuture
	private var _isCancelled = false

	public init(limit: TimeInterval) { extend(limit) }

	/// It goes on, so it gets this much time from now.
	public func extend(_ limit: TimeInterval) { _lock.withLock { _deadline = Date(timeIntervalSinceNow: limit) } }
	/// Stops an upload. An installation that iOS has started cannot be stopped.
	public func cancel() { _lock.withLock { _isCancelled = true } }
	public var isCancelled: Bool { _lock.withLock { _isCancelled } }
	public var isLate: Bool { _lock.withLock { _deadline < Date() } }
}

/// A connection to the services of iOS that are meant for paired computers, on this device itself.
///
/// All methods block. Several can run at the same time, each on its own thread. Whoever still uses the link keeps it
/// alive, so nothing is freed while a call hangs.
public final class DeviceLink: @unchecked Sendable {
	/// For iOS before 17.4.
	public static let lockdownPort = UInt16(LOCKDOWN_PORT)
	private static let _label = "Sign"

	private enum Way {
		case remote(adapter: OpaquePointer?, handshake: OpaquePointer?)
		case lockdown(provider: OpaquePointer?, heartbeat: Heartbeat)
	}
	private let _way: Way
	/// Opening services changes the connection, so only one is opened at a time.
	private let _opening = NSLock()

	// MARK: - Pairing files

	private enum PairingFile {
		/// Since iOS 17.4.
		case remote(OpaquePointer?)
		/// The one Finder and Xcode use as well.
		case lockdown(OpaquePointer?)

		init?(_ data: Data) {
			var file: OpaquePointer?
			let bytes = [UInt8](data)
			if DeviceLink._isFine(rp_pairing_file_from_bytes(bytes, UInt(bytes.count), &file)) {
				self = .remote(file)
			} else if DeviceLink._isFine(idevice_pairing_file_from_bytes(bytes, UInt(bytes.count), &file)) {
				self = .lockdown(file)
			} else {
				return nil
			}
		}
	}

	public static func isPairingFile(_ data: Data) -> Bool {
		switch PairingFile(data) {
		case .remote(let file): rp_pairing_file_free(file)
		case .lockdown(let file): idevice_pairing_file_free(file)
		case nil: return false
		}
		return true
	}

	// MARK: - Connection

	public init(host: String, port: UInt16, pairingFile: Data) throws {
		switch PairingFile(pairingFile) {
		case .remote(let file):
			defer { rp_pairing_file_free(file) }
			var adapter: OpaquePointer?, handshake: OpaquePointer?
			try Self._check(Self._withAddress(host, port) {
				tunnel_create_rppairing($0, $1, Self._label, file, nil, nil, &adapter, &handshake)
			})
			_way = .remote(adapter: adapter, handshake: handshake)
		case .lockdown(let file):
			var provider: OpaquePointer?
			// This takes over the file.
			try Self._check(Self._withAddress(host, port) { address, _ in
				idevice_tcp_provider_new(address, file, Self._label, &provider)
			})
			do {
				_way = .lockdown(provider: provider, heartbeat: try Heartbeat(provider))
			} catch {
				idevice_provider_free(provider)
				throw error
			}
		case nil:
			throw DeviceError("This is not a pairing file.")
		}
	}

	deinit {
		// This can take a moment, and the last user can be the main thread.
		let way = _way
		DispatchQueue.global(qos: .utility).async {
			switch way {
			case .remote(let adapter, let handshake):
				rsd_handshake_free(handshake)
				adapter_free(adapter)
			case .lockdown(let provider, let heartbeat):
				heartbeat.stop()
				idevice_provider_free(provider)
			}
		}
	}

	/// Older versions of iOS close the connection of a computer that does not answer to this.
	private final class Heartbeat: @unchecked Sendable {
		private let _lock = NSLock()
		private var _isStopped = false

		init(_ provider: OpaquePointer?) throws {
			var client: OpaquePointer?
			try DeviceLink._check(heartbeat_connect(provider, &client))
			let thread = Thread { [self] in
				defer { heartbeat_client_free(client) }
				var interval: UInt64 = 15
				while !_lock.withLock({ _isStopped }) {
					var next: UInt64 = 0
					guard
						DeviceLink._isFine(heartbeat_get_marco(client, interval, &next)),
						DeviceLink._isFine(heartbeat_send_polo(client))
					else {
						return
					}
					interval = next + 5
				}
			}
			thread.qualityOfService = .utility
			thread.start()
		}

		func stop() { _lock.withLock { _isStopped = true } }
	}

	/// Whether something answers at this port. Takes `seconds` at most.
	public static func answers(host: String, port: UInt16, within seconds: Double) -> Bool {
		let handle = socket(AF_INET, SOCK_STREAM, 0)
		guard handle >= 0 else { return false }
		defer { close(handle) }
		_ = fcntl(handle, F_SETFL, fcntl(handle, F_GETFL, 0) | O_NONBLOCK)
		if _withAddress(host, port, { connect(handle, $0, $1) }) == 0 { return true }
		guard errno == EINPROGRESS else { return false }
		var waiting = pollfd(fd: handle, events: Int16(POLLOUT), revents: 0)
		guard poll(&waiting, 1, Int32(seconds * 1000)) > 0 else { return false }
		var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
		getsockopt(handle, SOL_SOCKET, SO_ERROR, &error, &size)
		return error == 0
	}

	private static func _withAddress<T>(_ host: String, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
		var address = sockaddr_in()
		address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
		address.sin_family = sa_family_t(AF_INET)
		address.sin_port = port.bigEndian
		inet_pton(AF_INET, host, &address.sin_addr)
		return withUnsafePointer(to: &address) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
		}
	}

	private static func _check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
		guard let error else { return }
		defer { idevice_error_free(error) }
		throw DeviceError(error.pointee.message.map { String(cString: $0) } ?? "Error \(error.pointee.code)")
	}

	private static func _isFine(_ error: UnsafeMutablePointer<IdeviceFfiError>?) -> Bool {
		(try? _check(error)) != nil
	}

	private func _files() throws -> OpaquePointer? {
		try _opening.withLock {
			var client: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(afc_client_connect_rsd(adapter, handshake, &client))
			case .lockdown(let provider, _): try Self._check(afc_client_connect(provider, &client))
			}
			return client
		}
	}

	private func _installer() throws -> OpaquePointer? {
		try _opening.withLock {
			var client: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(installation_proxy_connect_rsd(adapter, handshake, &client))
			case .lockdown(let provider, _): try Self._check(installation_proxy_connect(provider, &client))
			}
			return client
		}
	}

	// MARK: - Apps

	/// What iOS knows about the apps that are not part of it, with everything from their Info.plist.
	public func apps() throws -> [[String: Any]] {
		let client = try _installer()
		defer { installation_proxy_client_free(client) }
		var result: UnsafeMutableRawPointer?, count = 0
		try Self._check(installation_proxy_get_apps(client, "User", nil, 0, &result, &count))
		return Self._take(result?.bindMemory(to: plist_t?.self, capacity: count), count)
	}

	/// The same for a single app. Nil if it is not installed.
	public func app(_ id: String) throws -> [String: Any]? {
		let client = try _installer()
		defer { installation_proxy_client_free(client) }
		var result: UnsafeMutableRawPointer?, count = 0
		try id.withCString { id in
			var ids: [UnsafePointer<CChar>?] = [id]
			try Self._check(installation_proxy_get_apps(client, "User", &ids, 1, &result, &count))
		}
		return Self._take(result?.bindMemory(to: plist_t?.self, capacity: count), count)
			.first { $0["CFBundleIdentifier"] as? String == id }
	}

	/// How many bytes an app and its data take. iOS has to count them, which can take a while.
	public func size(of id: String) throws -> (app: Int64?, data: Int64?) {
		let client = try _installer()
		defer { installation_proxy_client_free(client) }
		let options = plist_new_dict(), attributes = plist_new_array(), ids = plist_new_array()
		defer { plist_free(options) }
		for name in ["CFBundleIdentifier", "StaticDiskUsage", "DynamicDiskUsage"] {
			plist_array_append_item(attributes, plist_new_string(name))
		}
		plist_array_append_item(ids, plist_new_string(id))
		plist_dict_set_item(options, "ApplicationType", plist_new_string("User"))
		plist_dict_set_item(options, "ReturnAttributes", attributes)
		plist_dict_set_item(options, "BundleIDs", ids)
		var result: UnsafeMutablePointer<plist_t?>?, count = 0
		try Self._check(installation_proxy_browse(client, options, &result, &count))
		// Some versions of iOS ignore the ID and return all apps.
		let info = Self._take(result, count).first { $0["CFBundleIdentifier"] as? String == id }
		return ((info?["StaticDiskUsage"] as? NSNumber)?.int64Value, (info?["DynamicDiskUsage"] as? NSNumber)?.int64Value)
	}

	/// The provisioning profiles that are installed on the device.
	public func profiles() throws -> [Data] {
		let client = try _opening.withLock {
			var client: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(misagent_connect_rsd(adapter, handshake, &client))
			case .lockdown(let provider, _): try Self._check(misagent_connect(provider, &client))
			}
			return client
		}
		defer { misagent_client_free(client) }
		var items: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, sizes: UnsafeMutablePointer<Int>?, count = 0
		try Self._check(misagent_copy_all(client, &items, &sizes, &count))
		guard let items, let sizes else { return [] }
		defer { misagent_free_profiles(items, sizes, count) }
		return (0 ..< count).compactMap { index in items[index].map { Data(bytes: $0, count: sizes[index]) } }
	}

	/// Converts and frees a list from the library.
	private static func _take(_ items: UnsafeMutablePointer<plist_t?>?, _ count: Int) -> [[String: Any]] {
		guard let items else { return [] }
		defer { idevice_plist_array_free(items, UInt(count)) }
		return (0 ..< count).compactMap { index in
			var xml: UnsafeMutablePointer<CChar>?, length: UInt32 = 0
			plist_to_xml(items[index], &xml, &length)
			guard let xml else { return nil }
			defer { plist_mem_free(xml) }
			let data = Data(bytes: xml, count: Int(length))
			return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
		}
	}

	/// The icons from the home screen, as PNG. Leaves out those that iOS does not give.
	public func icons(of ids: [String], job: DeviceJob, found: (String, Data) -> Void) throws {
		guard !ids.isEmpty else { return }
		let client = try _opening.withLock {
			var client: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(springboard_services_connect_rsd(adapter, handshake, &client))
			case .lockdown(let provider, _): try Self._check(springboard_services_connect(provider, &client))
			}
			return client
		}
		defer { springboard_services_free(client) }
		for id in ids where !job.isCancelled {
			job.extend(15)
			var result: UnsafeMutableRawPointer?, size = 0
			guard Self._isFine(springboard_services_get_icon(client, id, &result, &size)), let result else { continue }
			defer { idevice_data_free(result.assumingMemoryBound(to: UInt8.self), UInt(size)) }
			found(id, Data(bytes: result, count: size))
		}
	}

	public func uninstall(_ id: String) throws {
		let client = try _installer()
		defer { installation_proxy_client_free(client) }
		try Self._check(installation_proxy_uninstall(client, id, nil))
	}

	public enum Step: Sendable {
		case uploading(Double)
		case installing(Double)
	}

	/// Installs or updates an app. `report` is called on other threads.
	public func install(_ package: URL, job: DeviceJob, report: @escaping @Sendable (Step) -> Void) throws {
		let folder = "PublicStaging", path = "/\(folder)/\(UUID().uuidString).ipa"
		let files = try _files()
		defer { afc_client_free(files) }
		_ = Self._isFine(afc_make_directory(files, folder))  // it may be there already
		// iOS takes what it needs, so nothing has to stay.
		defer { _ = Self._isFine(afc_remove_path(files, path)) }
		try _upload(package, to: path, files, job) { report(.uploading($0)) }

		let client = try _installer()
		defer { installation_proxy_client_free(client) }
		if job.isCancelled { throw CancellationError() }
		// Large apps can stay at the same percentage for minutes.
		job.extend(600)
		report(.installing(0))
		let progress = Progress { percent in
			job.extend(600)
			report(.installing(Double(percent) / 100))
		}
		try withExtendedLifetime(progress) {
			try Self._check(installation_proxy_install_with_callback(client, path, nil, { percent, context in
				guard let context else { return }
				Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue().report(percent)
			}, Unmanaged.passUnretained(progress).toOpaque()))
		}
	}

	private final class Progress {
		let report: (UInt64) -> Void
		init(_ report: @escaping (UInt64) -> Void) { self.report = report }
	}

	private func _upload(
		_ package: URL, to path: String, _ files: OpaquePointer?, _ job: DeviceJob, _ report: (Double) -> Void
	) throws {
		let source = try FileHandle(forReadingFrom: package)
		defer { try? source.close() }
		let size = try source.seekToEnd()
		try source.seek(toOffset: 0)

		var target: OpaquePointer?
		try Self._check(afc_file_open(files, path, AfcWrOnly, &target))
		var isOpen = true
		defer { if isOpen { _ = Self._isFine(afc_file_close(target)) } }
		var written: UInt64 = 0
		while true {
			if job.isCancelled { throw CancellationError() }
			let isDone = try autoreleasepool {
				guard let part = try source.read(upToCount: 4 << 20), !part.isEmpty else { return true }
				try part.withUnsafeBytes { bytes in
					try Self._check(afc_file_write(target, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
				}
				written += UInt64(part.count)
				return false
			}
			if isDone { break }
			job.extend(60)
			report(Double(written) / Double(max(size, 1)))
		}
		isOpen = false
		try Self._check(afc_file_close(target))
	}
}

// MARK: - Files of an app

/// A file or folder in the data of an app.
public struct DeviceFile: Hashable, Identifiable, Sendable {
	public let path: String
	public let isFolder: Bool
	public let size: Int64
	public let modified: Date?
	public var name: String { (path as NSString).lastPathComponent }
	public var id: String { path }
}

extension DeviceLink {
	/// The data of an app. Without `all` only its documents, which the app has to share. iOS gives everything only for
	/// apps that were signed for development.
	public func files<T>(of id: String, all: Bool, _ work: (Files) throws -> T) throws -> T {
		let house = try _opening.withLock {
			var house: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(house_arrest_client_connect_rsd(adapter, handshake, &house))
			case .lockdown(let provider, _): try Self._check(house_arrest_client_connect(provider, &house))
			}
			return house
		}
		// Both take over the client, even if they fail.
		var client: OpaquePointer?
		try Self._check(all ? house_arrest_vend_container(house, id, &client) : house_arrest_vend_documents(house, id, &client))
		defer { afc_client_free(client) }
		return try work(Files(link: self, client: client))
	}

	public struct Files {
		fileprivate let link: DeviceLink
		fileprivate let client: OpaquePointer?

		public func list(_ folder: String) throws -> [DeviceFile] {
			var entries: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, count = 0
			try DeviceLink._check(afc_list_directory(client, folder, &entries, &count))
			return DeviceLink._take(entries, count).filter { $0 != "." && $0 != ".." }.compactMap { name in
				file((folder as NSString).appendingPathComponent(name))
			}
		}

		/// Nil if it does not exist or cannot be read.
		public func file(_ path: String) -> DeviceFile? {
			var info = AfcFileInfo()
			guard DeviceLink._isFine(afc_get_file_info(client, path, &info)) else { return nil }
			defer { afc_file_info_free(&info) }
			return DeviceFile(
				path: path,
				isFolder: info.st_ifmt.map { String(cString: $0) } == "S_IFDIR",
				size: Int64(info.size),
				modified: info.modified > 0 ? Date(timeIntervalSince1970: Double(info.modified)) : nil
			)
		}

		public func read(_ path: String, to target: URL, job: DeviceJob, report: (Int) -> Void = { _ in }) throws {
			var source: OpaquePointer?
			try DeviceLink._check(afc_file_open(client, path, AfcRdOnly, &source))
			defer { _ = DeviceLink._isFine(afc_file_close(source)) }
			FileManager.default.createFile(atPath: target.path, contents: nil)
			let file = try FileHandle(forWritingTo: target)
			defer { try? file.close() }
			while true {
				if job.isCancelled { throw CancellationError() }
				var data: UnsafeMutablePointer<UInt8>?, count = 0
				try DeviceLink._check(afc_file_read(source, &data, 1 << 20, &count))
				guard let data else { break }
				defer { afc_file_read_data_free(data, count) }
				if count == 0 { break }
				try file.write(contentsOf: Data(bytes: data, count: count))
				job.extend(60)
				report(count)
			}
		}

		/// Replaces a file with the same name.
		public func write(_ source: URL, to path: String, job: DeviceJob, report: (Double) -> Void = { _ in }) throws {
			try link._upload(source, to: path, client, job, report)
		}

		public func delete(_ file: DeviceFile) throws {
			try DeviceLink._check(file.isFolder ? afc_remove_path_and_contents(client, file.path) : afc_remove_path(client, file.path))
		}
	}

	/// Converts and frees a list of names from the library.
	fileprivate static func _take(_ items: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, _ count: Int) -> [String] {
		guard let items else { return [] }
		return (0 ..< count).compactMap { index in
			guard let item = items[index] else { return nil }
			defer { idevice_string_free(item) }
			return String(cString: item)
		}
	}
}

// MARK: - Crash reports

extension DeviceLink {
	private func _crashes<T>(_ work: (OpaquePointer?) throws -> T) throws -> T {
		let client = try _opening.withLock {
			var client: OpaquePointer?
			switch _way {
			case .remote(let adapter, let handshake): try Self._check(crash_report_client_connect_rsd(adapter, handshake, &client))
			case .lockdown(let provider, _):
				// iOS puts the newest ones where they can be read. The library cannot ask for that in the other way.
				_ = Self._isFine(crash_report_flush(provider))
				try Self._check(crash_report_client_connect(provider, &client))
			}
			return client
		}
		defer { crash_report_client_free(client) }
		return try work(client)
	}

	/// The names of all reports of a program, also of those iOS already sent to Apple.
	public func crashReports(of program: String) throws -> [String] {
		try _crashes { client in
			var found: [String] = []
			for folder in ["", "Retired"] {
				var entries: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, count = 0
				let error = crash_report_client_ls(client, folder.isEmpty ? nil : folder, &entries, &count)
				if folder.isEmpty { try Self._check(error) } else if !Self._isFine(error) { continue }
				found += Self._take(entries, count)
					.filter { $0.hasPrefix(program + "-") || $0.hasPrefix(program + ".") }
					.map { folder.isEmpty ? $0 : folder + "/" + $0 }
			}
			return found
		}
	}

	public func crashReport(_ name: String) throws -> Data {
		try _crashes { client in
			var data: UnsafeMutablePointer<UInt8>?, size = 0
			try Self._check(crash_report_client_pull(client, name, &data, &size))
			guard let data else { return Data() }
			defer { idevice_data_free(data, UInt(size)) }
			return Data(bytes: data, count: size)
		}
	}

	public func deleteCrashReports(_ names: [String]) throws {
		try _crashes { client in for name in names { try Self._check(crash_report_client_remove(client, name)) } }
	}
}
