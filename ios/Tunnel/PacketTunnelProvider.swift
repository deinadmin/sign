//
//  PacketTunnelProvider.swift
//  Tunnel
//
//  The idea comes from LocalDevVPN (StosVPN) by the SideStore Team.
//

import NetworkExtension

/// A VPN that ends on this device. Packets to `peer` come straight back, with sender and receiver swapped.
/// iOS then sees a connection from another address and answers it like one from a computer.
final class PacketTunnelProvider: NEPacketTunnelProvider {
	override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
		let saved = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
		let own = options?["own"] as? String ?? saved?["own"] as? String ?? "10.7.1.1"
		let peer = options?["peer"] as? String ?? saved?["peer"] as? String ?? "10.7.0.1"

		// Only the peer goes through the tunnel, so the internet connection stays as it is.
		let ipv4 = NEIPv4Settings(addresses: [own], subnetMasks: ["255.255.255.255"])
		ipv4.includedRoutes = [NEIPv4Route(destinationAddress: peer, subnetMask: "255.255.255.255")]
		ipv4.excludedRoutes = [.default()]
		let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: peer)
		settings.ipv4Settings = ipv4

		setTunnelNetworkSettings(settings) { [weak self] error in
			if error == nil { self?.reflect() }
			completionHandler(error)
		}
	}

	override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
		completionHandler()
	}

	private func reflect() {
		packetFlow.readPackets { [weak self] packets, protocols in
			guard let self else { return }
			packetFlow.writePackets(packets.map(Self.swapped), withProtocols: protocols)
			reflect()
		}
	}

	/// The checksums stay valid, because they are sums that contain both addresses.
	private static func swapped(_ packet: Data) -> Data {
		guard packet.count >= 20, packet[packet.startIndex] >> 4 == 4 else { return packet }
		let start = packet.startIndex
		var result = packet
		result.replaceSubrange(start + 12 ..< start + 16, with: packet[start + 16 ..< start + 20])
		result.replaceSubrange(start + 16 ..< start + 20, with: packet[start + 12 ..< start + 16])
		return result
	}
}
