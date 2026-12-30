// Makes a pairing file for an iPhone or iPad that is connected with a cable: pair <output> [udid]
import Foundation
import IDevice

func fail(_ text: String) -> Never {
	FileHandle.standardError.write(Data((text + "\n").utf8))
	exit(1)
}

func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ step: String) {
	guard let error else { return }
	fail("\(step): \(error.pointee.message.map { String(cString: $0) } ?? "unknown error") (\(error.pointee.code))")
}

let arguments = CommandLine.arguments
guard arguments.count > 1 else { fail("Usage: pair <output> [udid]") }

var connection: OpaquePointer?
check(idevice_usbmuxd_new_default_connection(0, &connection), "Looking for devices")
var list: UnsafeMutablePointer<OpaquePointer?>?
var count: Int32 = 0
check(idevice_usbmuxd_get_devices(connection, &list, &count), "Looking for devices")

let cable: UInt8 = 1
let devices: [(udid: String, id: UInt32)] = (0 ..< Int(count)).compactMap { index in
	guard let device = list?[index], idevice_usbmuxd_device_get_connection_type(device) == cable,
		let udid = idevice_usbmuxd_device_get_udid(device) else { return nil }
	return (String(cString: udid), idevice_usbmuxd_device_get_device_id(device))
}
let wanted = arguments.count > 2 ? devices.filter { $0.udid == arguments[2] } : devices
guard let device = wanted.first else { fail("Connect the device with a cable, unlock it and try again.") }
guard wanted.count == 1 else { fail("Several devices are connected. Add one of these: " + wanted.map(\.udid).joined(separator: ", ")) }

var address: OpaquePointer?, provider: OpaquePointer?, file: OpaquePointer?
check(idevice_usbmuxd_default_addr_new(&address), "Connecting")
check(usbmuxd_provider_new(address, 0, device.udid, device.id, "Sign", &provider), "Connecting")
print("Pairing. Unlock the device and confirm if it asks.")
check(tunnel_pair_usb(provider, "Sign VPN Test", nil, nil, &file), "Pairing")
umask(0o077)  // only this user may read it
check(rp_pairing_file_write(file, arguments[1]), "Saving")
print("Saved: \(arguments[1])")
