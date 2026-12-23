//
//  NetworkState.swift
//  ff00led
//
//  Created by Minh Ton on 23/12/26.
//

import Darwin
import Foundation

struct NetworkState {
    private(set) var wifiAddress: String?
    private(set) var hotspotAddress: String?
    private(set) var hasCellular = false
    private(set) var hasVPN = false
    
    var localIPv4Address: String? {
        wifiAddress ?? hotspotAddress
    }
    
    var summary: String {
        [
            "Wi-Fi \(wifiAddress == nil ? "off" : "on")",
            "Hotspot \(hotspotAddress == nil ? "off" : "on")",
            "Cellular \(hasCellular ? "on" : "off")",
            "VPN \(hasVPN ? "on" : "off")",
        ].joined(separator: ", ")
    }
    
    static func current() -> NetworkState {
        var state = NetworkState()
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return state }
        defer { freeifaddrs(interfaces) }
        
        for interface in sequence(first: interfaces, next: { $0?.pointee.ifa_next }) {
            guard let interface = interface?.pointee,
                  let address = interface.ifa_addr,
                  interface.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            
            let name = String(cString: interface.ifa_name)
            let isIPv4 = address.pointee.sa_family == sa_family_t(AF_INET)
            let isIPv6 = address.pointee.sa_family == sa_family_t(AF_INET6)
            
            if name == "en0", isIPv4 {
                state.wifiAddress = numericAddress(address)
            } else if name.hasPrefix("bridge"), isIPv4 {
                state.hotspotAddress = numericAddress(address)
            } else if name.hasPrefix("pdp_ip"), isIPv4 || isIPv6 {
                state.hasCellular = true
            } else if name.hasPrefix("utun"), isIPv4 {
                state.hasVPN = true
            }
        }
        return state
    }
    
    private static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(
            address,
            socklen_t(address.pointee.sa_len),
            &host,
            socklen_t(host.count),
            nil,
            0,
            NI_NUMERICHOST
        )
        return result == 0 ? String(cString: host) : nil
    }
}
