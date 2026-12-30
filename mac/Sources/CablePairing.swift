import Foundation
import IDevice

/// Makes the file that lets Sign on an iPhone talk to iOS like a paired computer. For this the iPhone has to be
/// connected with a cable.
///
/// The file gives far-reaching access to that device. It is only kept in memory until it is in the encrypted mailbox
/// of the device, and must never be logged.
nonisolated enum CablePairing {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private struct Attached { let udid: String; let id: UInt32 }

    /// The UDIDs of the devices that are connected with a cable.
    static func attached() async -> Set<String> {
        await (try? run(limit: 10) { try withConnection { try devices($0) } }).map { Set($0.map(\.udid)) } ?? []
    }

    /// `isOld` is for iOS before 17.4, which only knows the file that Finder and Xcode use as well.
    static func make(for udid: String, isOld: Bool) async throws -> Data {
        try await run(limit: 60) {
            try withConnection { connection in
                guard let device = try devices(connection).first(where: { $0.udid == udid }) else {
                    throw Failure("Connect the device with a cable.")
                }
                return isOld ? try record(of: device, connection) : try pair(device)
            }
        }
    }

    private static func pair(_ device: Attached) throws -> Data {
        var address: OpaquePointer?, provider: OpaquePointer?, file: OpaquePointer?
        try check(idevice_usbmuxd_default_addr_new(&address))
        try check(usbmuxd_provider_new(address, 0, device.udid, device.id, "Sign", &provider))  // takes over the address
        defer { idevice_provider_free(provider) }
        try check(tunnel_pair_usb(provider, "Sign", nil, nil, &file))
        defer { rp_pairing_file_free(file) }
        return try bytes { rp_pairing_file_to_bytes(file, $0, $1) }
    }

    private static func record(of device: Attached, _ connection: OpaquePointer?) throws -> Data {
        var file: OpaquePointer?
        try check(idevice_usbmuxd_get_pair_record(connection, device.udid, &file))
        defer { idevice_pairing_file_free(file) }
        return try bytes { idevice_pairing_file_serialize(file, $0, $1) }
    }

    private static func withConnection<T>(_ work: (OpaquePointer?) throws -> T) throws -> T {
        var connection: OpaquePointer?
        try check(idevice_usbmuxd_new_default_connection(0, &connection))
        defer { idevice_usbmuxd_connection_free(connection) }
        return try work(connection)
    }

    private static func devices(_ connection: OpaquePointer?) throws -> [Attached] {
        var list: UnsafeMutablePointer<OpaquePointer?>?, count: Int32 = 0
        try check(idevice_usbmuxd_get_devices(connection, &list, &count))
        defer { idevice_usbmuxd_device_list_free(list, count) }
        let cable: UInt8 = 1
        return (0..<Int(count)).compactMap { index in
            guard let device = list?[index], idevice_usbmuxd_device_get_connection_type(device) == cable,
                  let udid = idevice_usbmuxd_device_get_udid(device) else { return nil }
            defer { idevice_string_free(udid) }
            return Attached(udid: String(cString: udid), id: idevice_usbmuxd_device_get_device_id(device))
        }
    }

    private static func bytes(
        _ write: (UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, UnsafeMutablePointer<UInt>) -> UnsafeMutablePointer<IdeviceFfiError>?
    ) throws -> Data {
        var data: UnsafeMutablePointer<UInt8>?, size: UInt = 0
        try check(write(&data, &size))
        guard let data, size > 0 else { throw Failure("The pairing file is empty.") }
        defer { idevice_data_free(data, size) }
        return Data(bytes: data, count: Int(size))
    }

    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
        guard let error else { return }
        defer { idevice_error_free(error) }
        throw Failure(error.pointee.message.map { String(cString: $0) } ?? "Error \(error.pointee.code)")
    }

    /// The library blocks and has no time limit of its own.
    private static func run<T: Sendable>(limit: Double, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            let once = Once(done)
            DispatchQueue.global(qos: .userInitiated).async { once.finish(Result { try work() }) }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) { once.finish(.failure(Failure("The device did not answer."))) }
        }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private var done: CheckedContinuation<T, Error>?
        private let lock = NSLock()
        init(_ done: CheckedContinuation<T, Error>) { self.done = done }
        func finish(_ result: Result<T, Error>) {
            lock.withLock {
                done?.resume(with: result)
                done = nil
            }
        }
    }
}
