import Darwin
import Foundation
import SystemConfiguration
import TaskScopeCore

/// 网络接口计数。
///
/// 用 sysctl(NET_RT_IFLIST2) 读取 64 位的 if_data64 计数器（getifaddrs 返回的是
/// 32 位计数器，超过 4 GB 会回绕）。接口的显示名称和类型来自 SystemConfiguration。
/// 这些都是整机（按接口）数据；macOS 没有逐进程网络流量的公开接口。
public final class NetworkSampler {
    struct InterfaceMeta {
        var displayName: String?
        var kind: NetworkInterfaceKind
        var configured: Bool
    }

    private var meta: [String: InterfaceMeta] = [:]
    private var metaLoadedAt: Date?

    public init() {}

    public func sample() -> [NetworkInterfaceCounters] {
        refreshMetaIfNeeded()
        let addresses = Self.addresses()

        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        let mibCount = u_int(mib.count)
        var length = 0
        guard sysctl(&mib, mibCount, nil, &length, nil, 0) == 0, length > 0 else { return [] }
        // 两次调用之间接口可能增加，多留一些空间。
        length += 4096
        var buffer = [UInt8](repeating: 0, count: length)
        let rc = buffer.withUnsafeMutableBytes { raw -> Int32 in
            sysctl(&mib, mibCount, raw.baseAddress, &length, nil, 0)
        }
        guard rc == 0 else { return [] }
        let total = length

        var result: [NetworkInterfaceCounters] = []
        buffer.withUnsafeBytes { raw in
            var offset = 0
            let headerSize = MemoryLayout<if_msghdr>.size
            while offset + headerSize <= total {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0 else { break }
                defer { offset += messageLength }
                guard Int32(header.ifm_type) == RTM_IFINFO2,
                      offset + MemoryLayout<if_msghdr2>.size <= total else { continue }
                let msg = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                guard if_indextoname(UInt32(msg.ifm_index), &nameBuffer) != nil else { continue }
                let name = String(cString: nameBuffer)
                let flags = Int32(msg.ifm_flags)
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                let info = meta[name]
                let kind: NetworkInterfaceKind = isLoopback ? .loopback : (info?.kind ?? Self.guessKind(name))
                let data = msg.ifm_data
                result.append(NetworkInterfaceCounters(
                    bsdName: name,
                    displayName: info?.displayName,
                    kind: kind,
                    bytesIn: data.ifi_ibytes,
                    bytesOut: data.ifi_obytes,
                    packetsIn: data.ifi_ipackets,
                    packetsOut: data.ifi_opackets,
                    linkSpeedBitsPerSecond: data.ifi_baudrate > 0 ? data.ifi_baudrate : nil,
                    isUp: (flags & IFF_UP) != 0,
                    isConfigured: info?.configured ?? false,
                    addresses: addresses[name] ?? []
                ))
            }
        }
        return result
    }

    /// 每 60 秒刷新一次接口名称与类型（插拔网卡后能更新）。
    private func refreshMetaIfNeeded() {
        if let t = metaLoadedAt, Date().timeIntervalSince(t) < 60 { return }
        metaLoadedAt = Date()
        var next: [String: InterfaceMeta] = [:]
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            meta = next
            return
        }
        for iface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            let display = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?
            let type = SCNetworkInterfaceGetInterfaceType(iface) as String?
            next[bsd] = InterfaceMeta(displayName: display, kind: Self.kind(forSCType: type, bsd: bsd), configured: true)
        }
        meta = next
    }

    static func kind(forSCType type: String?, bsd: String) -> NetworkInterfaceKind {
        guard let type else { return guessKind(bsd) }
        if type == (kSCNetworkInterfaceTypeIEEE80211 as String) { return .wifi }
        if type == (kSCNetworkInterfaceTypeEthernet as String) { return .ethernet }
        if type == (kSCNetworkInterfaceTypeBridge as String) { return .bridge }
        if type == (kSCNetworkInterfaceTypeWWAN as String) { return .cellular }
        if type == (kSCNetworkInterfaceTypePPP as String) || type == (kSCNetworkInterfaceTypeIPSec as String) || type == (kSCNetworkInterfaceTypeL2TP as String) { return .vpn }
        return guessKind(bsd)
    }

    static func guessKind(_ bsd: String) -> NetworkInterfaceKind {
        if bsd.hasPrefix("lo") { return .loopback }
        if bsd.hasPrefix("utun") || bsd.hasPrefix("ipsec") || bsd.hasPrefix("ppp") || bsd.hasPrefix("tun") || bsd.hasPrefix("tap") { return .vpn }
        if bsd.hasPrefix("bridge") { return .bridge }
        if bsd.hasPrefix("pdp_ip") { return .cellular }
        return .other
    }

    /// 每个接口的 IPv4 / IPv6 地址。
    static func addresses() -> [String: [String]] {
        var result: [String: [String]] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let addr = entry.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            var text = String(cString: host)
            // 去掉 IPv6 链路本地地址的 %接口 后缀。
            if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
            result[name, default: []].append(text)
        }
        return result
    }
}
