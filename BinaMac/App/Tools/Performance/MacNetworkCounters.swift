import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

enum MacNetworkCounters {
    static func read() -> PerformanceCounters.Network? {
        let links = interfaceData()
        for family in ["IPv4", "IPv6"] {
            let state = SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString) as? [String: Any]
            guard let name = state?["PrimaryInterface"] as? String,
                let data = links[if_nametoindex(name)], let reading = counters(name: name, data: data)
            else { continue }
            return reading
        }

        // A VPN can become the primary interface without exposing a link speed.
        for index in links.keys.sorted() {
            var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            let name = buffer.withUnsafeMutableBufferPointer {
                if_indextoname(index, $0.baseAddress).flatMap { String(validatingCString: $0) }
            }
            guard let name, name.hasPrefix("en"), let data = links[index],
                let reading = counters(name: name, data: data)
            else { continue }
            return reading
        }
        return nil
    }

    private static func counters(name: String, data: if_msghdr2) -> PerformanceCounters.Network? {
        let wifiRate = CWWiFiClient.shared().interface(withName: name)?.transmitRate() ?? 0
        let speed = wifiRate > 0 ? wifiRate * 1_000_000 : Double(data.ifm_data.ifi_baudrate)
        guard speed.isFinite, speed > 0 else { return nil }
        return PerformanceCounters.Network(
            index: UInt32(data.ifm_index), bitsPerSecond: speed,
            receivedBytes: data.ifm_data.ifi_ibytes, sentBytes: data.ifm_data.ifi_obytes)
    }

    private static func interfaceData() -> [UInt32: if_msghdr2] {
        var request = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&request, UInt32(request.count), nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        var storage = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, UInt32(request.count), &storage, &size, nil, 0) == 0 else { return [:] }

        // NET_RT_IFLIST2 keeps the full 64-bit byte counters and interleaves different message types.
        return storage.withUnsafeBytes { bytes in
            var interfaces: [UInt32: if_msghdr2] = [:]
            var offset = 0
            while size - offset >= 4 {
                let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= size - offset else { break }
                if bytes[offset + 2] == RTM_VERSION, bytes[offset + 3] == RTM_IFINFO2,
                    length >= MemoryLayout<if_msghdr2>.size
                {
                    let data = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if data.ifm_flags & IFF_UP != 0, data.ifm_flags & IFF_RUNNING != 0 {
                        interfaces[UInt32(data.ifm_index)] = data
                    }
                }
                offset += length
            }
            return interfaces
        }
    }
}
