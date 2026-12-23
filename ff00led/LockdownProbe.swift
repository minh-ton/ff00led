//
//  LockdownProbe.swift
//  ff00led
//
//  Created by Minh Ton on 23/12/26.
//

import Darwin
import Foundation

enum ProbeOutcome {
    case reached(serviceType: String, milliseconds: Int)
    case dropped(reason: String)
    case blocked(reason: String)
    case skipped(reason: String)
}

enum ProbeTarget: CaseIterable {
    case modifiedLinkLocal
    case mappedInterfaceAddress
    case plainLinkLocal
    
    var title: String {
        switch self {
        case .modifiedLinkLocal: return "fe80:ff00::1"
        case .mappedInterfaceAddress: return "::ffff:<Wi-Fi or hotspot IP>"
        case .plainLinkLocal: return "fe80::1"
        }
    }
}

enum LockdownProbe {
    private static let port: UInt16 = 62078
    private static let timeoutMilliseconds: Int32 = 2000
    private static let maximumReplyLength = 65536
    
    private enum Failure: Error {
        case connect(String)
        case reply(String)
    }
    
    static func run(_ target: ProbeTarget) -> ProbeOutcome {
        let start = DispatchTime.now()
        
        do {
            let descriptor: Int32
            switch target {
            case .modifiedLinkLocal:
                descriptor = try connectSocket(to: "fe80:ff00::1")
            case .mappedInterfaceAddress:
                guard let address = NetworkState.current().localIPv4Address else {
                    return .skipped(reason: "No Wi-Fi or hotspot address")
                }
                descriptor = try connectSocket(to: "::ffff:\(address)")
            case .plainLinkLocal:
                descriptor = try connectSocket(to: "fe80::1")
            }
            defer { close(descriptor) }
            
            let serviceType = try queryType(on: descriptor)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
            return .reached(serviceType: serviceType, milliseconds: Int(elapsed / 1_000_000))
        } catch Failure.connect(let reason) {
            return .blocked(reason: reason)
        } catch Failure.reply(let reason) {
            return .dropped(reason: reason)
        } catch {
            return .dropped(reason: error.localizedDescription)
        }
    }
    
    // MARK: - Connecting
    
    private static func connectSocket(to text: String) throws -> Int32 {
        var loopbackIndex = if_nametoindex("lo0")
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        guard inet_pton(AF_INET6, text, &address.sin6_addr) == 1 else {
            throw Failure.connect("Invalid address")
        }
        if text.hasPrefix("fe80") {
            address.sin6_scope_id = loopbackIndex
        }
        
        let descriptor = try makeSocket()
        setsockopt(descriptor, IPPROTO_IPV6, IPV6_BOUND_IF, &loopbackIndex, socklen_t(MemoryLayout<UInt32>.size))
        try connect(descriptor, to: address)
        return descriptor
    }
    
    private static func makeSocket() throws -> Int32 {
        let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw Failure.connect(errorDescription(errno))
        }
        
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        return descriptor
    }
    
    private static func connect(_ descriptor: Int32, to address: sockaddr_in6) throws {
        let result = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        
        var code = result == 0 ? 0 : errno
        if code == EINPROGRESS {
            guard waitUntilReady(descriptor, for: POLLOUT) else {
                close(descriptor)
                throw Failure.connect("Timed out")
            }
            var length = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &code, &length) != 0 {
                code = errno
            }
        }
        
        guard code == 0 else {
            close(descriptor)
            throw Failure.connect(errorDescription(code))
        }
    }
    
    // MARK: - Lockdown messages
    
    private static func queryType(on descriptor: Int32) throws -> String {
        let body = try PropertyListSerialization.data(
            fromPropertyList: ["Label": "ff00led", "Request": "QueryType"],
            format: .xml,
            options: 0
        )
        var message = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        message.append(body)
        try send(message, on: descriptor)
        
        let header = try receive(4, on: descriptor)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= maximumReplyLength else {
            throw Failure.reply("Unexpected reply length")
        }
        
        let reply = try PropertyListSerialization.propertyList(from: receive(length, on: descriptor), format: nil)
        guard let type = (reply as? [String: Any])?["Type"] as? String else {
            throw Failure.reply("Unexpected reply")
        }
        return type
    }
    
    private static func send(_ data: Data, on descriptor: Int32) throws {
        var remaining = data
        while !remaining.isEmpty {
            guard waitUntilReady(descriptor, for: POLLOUT) else {
                throw Failure.reply("Timed out")
            }
            let count = remaining.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }
            guard count > 0 else {
                throw Failure.reply(errorDescription(errno))
            }
            remaining = Data(remaining.dropFirst(count))
        }
    }
    
    private static func receive(_ length: Int, on descriptor: Int32) throws -> Data {
        var data = Data()
        while data.count < length {
            guard waitUntilReady(descriptor, for: POLLIN) else {
                throw Failure.reply("Timed out")
            }
            var buffer = [UInt8](repeating: 0, count: length - data.count)
            let count = recv(descriptor, &buffer, buffer.count, 0)
            guard count != 0 else {
                throw Failure.reply("Connection closed")
            }
            guard count > 0 else {
                throw Failure.reply(errorDescription(errno))
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
    
    // MARK: - Helpers
    
    private static func waitUntilReady(_ descriptor: Int32, for events: Int32) -> Bool {
        var entry = pollfd(fd: descriptor, events: Int16(events), revents: 0)
        return poll(&entry, 1, timeoutMilliseconds) > 0
    }
    
    private static func errorDescription(_ code: Int32) -> String {
        "\(String(cString: strerror(code))) (\(code))"
    }
}
