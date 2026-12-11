import Foundation

// 逐进程端口：正在监听的 TCP 端口、绑定了本地端口的 UDP 套接字、已建立的 TCP 连接数。
//
// 平台层用 libproc（PROC_PIDLISTFDS + PROC_PIDFDSOCKETINFO）读取，与不加 sudo 的
// `lsof -i` 同源：只能读当前用户自己的进程，其他用户（root、_mdnsresponder 等）的进程是「无权限」。

/// 进程正在监听的一个本地端口。
public struct ListeningPort: Sendable, Hashable, Comparable, CustomStringConvertible {
    public enum Transport: String, Sendable, Codable, CaseIterable {
        case tcp, udp

        public var label: String { rawValue.uppercased() }
    }

    public var transport: Transport
    public var port: UInt16
    /// 本地地址。`*` 表示所有地址；其他如 `127.0.0.1`、`[::1]`。
    public var address: String

    public init(transport: Transport, port: UInt16, address: String = "*") {
        self.transport = transport
        self.port = port
        self.address = address
    }

    /// 例如 `*:3000`、`127.0.0.1:5432`。
    public var endpoint: String { "\(address):\(port)" }

    public var description: String { "\(transport.label) \(endpoint)" }

    public static func < (a: ListeningPort, b: ListeningPort) -> Bool {
        if a.port != b.port { return a.port < b.port }
        if a.transport != b.transport { return a.transport == .tcp }
        return a.address < b.address
    }

    /// 把套接字的本地地址规整成显示用的文字：全零地址显示为 `*`。
    public static func displayAddress(_ raw: String) -> String {
        switch raw {
        case "", "0.0.0.0", "::", "[::]": return "*"
        default: return raw
        }
    }
}

/// 一个进程的端口占用情况。
public struct ProcessPorts: Sendable, Hashable {
    /// 正在监听的端口（TCP LISTEN，以及没有连接对端、绑定了本地端口的 UDP 套接字），已排序、去重。
    public private(set) var listening: [ListeningPort]
    /// 已建立（ESTABLISHED）的 TCP 连接数。
    public var establishedTCP: Int

    public init(listening: [ListeningPort], establishedTCP: Int = 0) {
        self.listening = Array(Set(listening)).sorted()
        self.establishedTCP = establishedTCP
    }

    public static let empty = ProcessPorts(listening: [])

    public var isEmpty: Bool { listening.isEmpty }

    /// 某个协议的端口号（同一端口在多个地址上监听只算一次），升序。
    public func ports(_ transport: ListeningPort.Transport) -> [UInt16] {
        Array(Set(listening.lazy.filter { $0.transport == transport }.map(\.port))).sorted()
    }

    public func contains(port: UInt16) -> Bool {
        listening.contains { $0.port == port }
    }

    /// 最小的监听端口，用于排序。
    public var lowestPort: UInt16? { listening.first?.port }

    /// 表格里显示的文字，例如 `TCP 3000, 5173 · UDP 5353`。没有监听端口时为空字符串。
    public var summary: String {
        var parts: [String] = []
        for transport in ListeningPort.Transport.allCases {
            let list = ports(transport)
            if !list.isEmpty {
                parts.append(transport.label + " " + list.map { String($0) }.joined(separator: ", "))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// 悬停提示里的完整说明，逐行列出地址。
    public var detail: String {
        var lines = listening.map(\.description)
        if lines.isEmpty { lines.append(L("没有正在监听的端口")) }
        lines.append(L("已建立的 TCP 连接：\(establishedTCP)"))
        return lines.joined(separator: "\n")
    }

    /// 合并多个进程（例如一个应用和它的辅助进程）的端口。至少有一个成员读得到时返回并集，
    /// `missing` 是读不到的成员数；全部读不到时返回第一个成员的状态。
    public static func merge(_ items: [Measured<ProcessPorts>]) -> (ports: Measured<ProcessPorts>, missing: Int) {
        let measured = items.compactMap(\.value)
        guard !measured.isEmpty else {
            let status = items.map(\.status).min() ?? .unsupported
            return (.withoutValue(status), 0)
        }
        let merged = ProcessPorts(
            listening: measured.flatMap(\.listening),
            establishedTCP: measured.reduce(0) { $0 + $1.establishedTCP }
        )
        return (.value(merged), items.count - measured.count)
    }

    /// CSV 里的写法：`tcp/*:3000;udp/*:5353`。
    public var csvValue: String {
        listening.map { "\($0.transport.rawValue)/\($0.endpoint)" }.joined(separator: ";")
    }
}

public enum PortOrdering {
    /// 有监听端口的进程无论升序降序都排在前面，然后是没有端口的，最后是读不到的；
    /// 有端口的进程之间按最小端口号排序。
    public static func compare(_ a: Measured<ProcessPorts>, _ b: Measured<ProcessPorts>, ascending: Bool) -> ComparisonResult {
        func rank(_ m: Measured<ProcessPorts>) -> Int {
            if let p = m.value { return p.isEmpty ? 1 : 0 }
            return 2 + m.status.rawValue
        }
        let ra = rank(a), rb = rank(b)
        if ra != rb { return ra < rb ? .orderedAscending : .orderedDescending }
        guard let x = a.value?.lowestPort, let y = b.value?.lowestPort, x != y else { return .orderedSame }
        return (x < y) == ascending ? .orderedAscending : .orderedDescending
    }
}

/// 一个搜索词能否当作端口号：`3000` 或 `:3000`。
public enum PortSearchTerm {
    /// 返回端口号，以及是否只匹配端口（带冒号前缀时不再匹配 PID 和名称）。
    public static func parse(_ term: String) -> (port: UInt16, portOnly: Bool)? {
        var digits = Substring(term)
        let portOnly = digits.hasPrefix(":")
        if portOnly { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.count <= 5, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = UInt16(digits) else { return nil }
        return (value, portOnly)
    }
}
