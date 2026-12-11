import Foundation

// MARK: - 搜索

/// 进程搜索。按空白拆成多个词，每个词都要命中名称、应用名、Bundle ID、用户、路径、PID 或端口之一。
/// 不区分大小写和变音符号；纯数字的词还会匹配 PID 前缀和完全相同的监听端口；
/// `:3000` 这样带冒号的词只匹配端口。
public struct ProcessSearch: Sendable, Equatable {
    public let terms: [String]

    public init(_ text: String) {
        terms = text
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0) }
            .filter { !$0.isEmpty }
    }

    public var isEmpty: Bool { terms.isEmpty }

    public func matches(_ record: ProcessRecord) -> Bool {
        guard !terms.isEmpty else { return true }
        return terms.allSatisfy { term in
            if let parsed = PortSearchTerm.parse(term) {
                if record.activity.ports.value?.contains(port: parsed.port) == true { return true }
                if parsed.portOnly { return false }
            }
            return Self.contains(record.name, term)
                || Self.contains(record.userName, term)
                || (record.executablePath.map { Self.contains($0, term) } ?? false)
                || Self.matchesPID(record.pid, term)
        }
    }

    public func matches(_ app: AppDescriptor) -> Bool {
        guard !terms.isEmpty else { return true }
        return terms.allSatisfy { term in termMatchesApp(term, app) }
    }

    /// 一个词是否命中应用或其任一成员（用于判断组的应用名是否命中）。
    func termMatchesApp(_ term: String, _ app: AppDescriptor) -> Bool {
        if PortSearchTerm.parse(term)?.portOnly == true { return false }
        return Self.contains(app.name, term)
            || (app.bundleIdentifier.map { Self.contains($0, term) } ?? false)
            || Self.matchesPID(app.pid, term)
    }

    static func contains(_ haystack: String, _ needle: String) -> Bool {
        haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func matchesPID(_ pid: Int32, _ term: String) -> Bool {
        guard term.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return String(pid).hasPrefix(term)
    }

    /// 过滤分段。应用名命中时保留整组；否则只保留命中的成员，组内一个都不命中时去掉整组。
    public func filter(_ sections: [ProcessSection]) -> [ProcessSection] {
        guard !terms.isEmpty else { return sections }
        return sections.compactMap { section in
            let items: [ProcessItem] = section.items.compactMap { item in
                switch item {
                case .single(let r):
                    return matches(r) ? item : nil
                case .group(var g):
                    if matches(g.app) { return item }
                    // 每个词可以由应用本身或成员命中。
                    let visible = g.members.filter { r in
                        terms.allSatisfy { t in termMatchesApp(t, g.app) || ProcessSearch([t]).matches(r) }
                    }
                    guard !visible.isEmpty else { return nil }
                    g.visibleMembers = visible
                    return .group(g)
                }
            }
            return items.isEmpty ? nil : ProcessSection(category: section.category, items: items)
        }
    }

    private init(_ terms: [String]) {
        self.terms = terms
    }
}

// MARK: - 排序

public enum ProcessSortKey: String, Sendable, Codable, CaseIterable {
    case name, pid, user, status, cpu, memory, diskRead, diskWrite, disk, threads, startTime, architecture, path, cpuTime
    // 活动监视器的列
    case network, networkReceive, networkSend, networkReceivedTotal, networkSentTotal
    case gpu, gpuTime, idleWakeups, power, energy
    case realMemory, virtualMemory, peakMemory, diskReadTotal, diskWriteTotal
    case parentPID, processGroup, nice, preventingSleep, sandbox, windowed, runningThreads
    case ports
    case compressedMemory, machPorts, powerScore, packetsIn, packetsOut, purgeableMemory
}

public struct ProcessSort: Sendable, Equatable, Codable {
    public var key: ProcessSortKey
    public var ascending: Bool

    public init(key: ProcessSortKey, ascending: Bool) {
        self.key = key
        self.ascending = ascending
    }

    /// 默认：按 CPU 从高到低。
    public static let `default` = ProcessSort(key: .cpu, ascending: false)

    /// 比较两条记录。返回 true 表示 a 排在 b 前面。相等时按名称再按 PID 保证顺序稳定，
    /// 避免刷新时行在相同值之间来回跳动。
    public func areInIncreasingOrder(_ a: ProcessRecord, _ b: ProcessRecord) -> Bool {
        let r = compare(a, b)
        if r != .orderedSame { return r == .orderedAscending }
        return Self.tieBreak(a.name, a.pid, b.name, b.pid)
    }

    public func compare(_ a: ProcessRecord, _ b: ProcessRecord) -> ComparisonResult {
        switch key {
        case .name: return Self.compareStrings(a.name, b.name, ascending)
        case .pid: return Self.compareValues(a.pid, b.pid, ascending)
        case .user: return Self.compareStrings(a.userName, b.userName, ascending)
        case .status: return Self.compareStrings(a.runState.label, b.runState.label, ascending)
        case .cpu: return MeasuredOrdering.compare(a.cpuCorePercent, b.cpuCorePercent, ascending: ascending)
        case .memory: return MeasuredOrdering.compare(a.memoryFootprint, b.memoryFootprint, ascending: ascending)
        case .diskRead: return MeasuredOrdering.compare(a.diskReadRate, b.diskReadRate, ascending: ascending)
        case .diskWrite: return MeasuredOrdering.compare(a.diskWriteRate, b.diskWriteRate, ascending: ascending)
        case .disk: return MeasuredOrdering.compare(Self.diskTotal(a), Self.diskTotal(b), ascending: ascending)
        case .threads: return MeasuredOrdering.compare(a.threadCount, b.threadCount, ascending: ascending)
        case .startTime: return Self.compareValues(a.identity.startMicroseconds, b.identity.startMicroseconds, ascending)
        case .architecture: return Self.compareStrings(a.architecture.label, b.architecture.label, ascending)
        case .path: return Self.compareStrings(a.executablePath ?? "", b.executablePath ?? "", ascending)
        case .cpuTime: return MeasuredOrdering.compare(a.cpuTimeTotal, b.cpuTimeTotal, ascending: ascending)
        case .network: return MeasuredOrdering.compare(a.networkRate, b.networkRate, ascending: ascending)
        case .networkReceive: return MeasuredOrdering.compare(a.activity.networkReceiveRate, b.activity.networkReceiveRate, ascending: ascending)
        case .networkSend: return MeasuredOrdering.compare(a.activity.networkSendRate, b.activity.networkSendRate, ascending: ascending)
        case .networkReceivedTotal: return MeasuredOrdering.compare(a.activity.networkReceivedTotal, b.activity.networkReceivedTotal, ascending: ascending)
        case .networkSentTotal: return MeasuredOrdering.compare(a.activity.networkSentTotal, b.activity.networkSentTotal, ascending: ascending)
        case .gpu: return MeasuredOrdering.compare(a.gpuPercent, b.gpuPercent, ascending: ascending)
        case .gpuTime: return MeasuredOrdering.compare(a.activity.gpuTimeTotal, b.activity.gpuTimeTotal, ascending: ascending)
        case .idleWakeups: return MeasuredOrdering.compare(a.activity.idleWakeupsRate, b.activity.idleWakeupsRate, ascending: ascending)
        case .power: return MeasuredOrdering.compare(a.activity.cpuPowerMilliwatts, b.activity.cpuPowerMilliwatts, ascending: ascending)
        case .energy: return MeasuredOrdering.compare(a.activity.energyTotalJoules, b.activity.energyTotalJoules, ascending: ascending)
        case .realMemory: return MeasuredOrdering.compare(a.residentMemory, b.residentMemory, ascending: ascending)
        case .virtualMemory: return MeasuredOrdering.compare(a.activity.virtualSize, b.activity.virtualSize, ascending: ascending)
        case .peakMemory: return MeasuredOrdering.compare(a.activity.peakFootprint, b.activity.peakFootprint, ascending: ascending)
        case .diskReadTotal: return MeasuredOrdering.compare(a.diskReadTotal, b.diskReadTotal, ascending: ascending)
        case .diskWriteTotal: return MeasuredOrdering.compare(a.diskWriteTotal, b.diskWriteTotal, ascending: ascending)
        case .parentPID: return Self.compareValues(a.parentPID, b.parentPID, ascending)
        case .processGroup: return Self.compareValues(a.activity.processGroupID ?? -1, b.activity.processGroupID ?? -1, ascending)
        case .nice: return Self.compareValues(a.nice ?? Int32.max, b.nice ?? Int32.max, ascending)
        case .preventingSleep: return MeasuredOrdering.compare(a.activity.preventsSleep.map { $0 ? 1 : 0 }, b.activity.preventsSleep.map { $0 ? 1 : 0 }, ascending: ascending)
        case .sandbox: return MeasuredOrdering.compare(a.activity.sandboxed.map { $0 ? 1 : 0 }, b.activity.sandboxed.map { $0 ? 1 : 0 }, ascending: ascending)
        case .windowed: return MeasuredOrdering.compare(a.activity.hasWindows.map { $0 ? 1 : 0 }, b.activity.hasWindows.map { $0 ? 1 : 0 }, ascending: ascending)
        case .runningThreads: return MeasuredOrdering.compare(a.activity.runningThreads, b.activity.runningThreads, ascending: ascending)
        case .ports: return PortOrdering.compare(a.activity.ports, b.activity.ports, ascending: ascending)
        case .compressedMemory: return MeasuredOrdering.compare(a.activity.compressedMemory, b.activity.compressedMemory, ascending: ascending)
        case .machPorts: return MeasuredOrdering.compare(a.activity.machPorts, b.activity.machPorts, ascending: ascending)
        case .powerScore: return MeasuredOrdering.compare(a.activity.powerScore, b.activity.powerScore, ascending: ascending)
        case .packetsIn: return MeasuredOrdering.compare(a.activity.networkPacketsInTotal, b.activity.networkPacketsInTotal, ascending: ascending)
        case .packetsOut: return MeasuredOrdering.compare(a.activity.networkPacketsOutTotal, b.activity.networkPacketsOutTotal, ascending: ascending)
        case .purgeableMemory: return MeasuredOrdering.compare(a.activity.purgeableMemory, b.activity.purgeableMemory, ascending: ascending)
        }
    }

    public func compare(_ a: ProcessItem, _ b: ProcessItem) -> ComparisonResult {
        switch (a, b) {
        case (.single(let x), .single(let y)):
            return compare(x, y)
        default:
            break
        }
        switch key {
        case .name: return Self.compareStrings(a.displayName, b.displayName, ascending)
        case .pid: return Self.compareValues(a.pid, b.pid, ascending)
        case .user: return Self.compareStrings(a.userName, b.userName, ascending)
        case .cpu: return MeasuredOrdering.compare(a.cpu.total, b.cpu.total, ascending: ascending)
        case .memory: return MeasuredOrdering.compare(a.memory.total, b.memory.total, ascending: ascending)
        case .diskRead: return MeasuredOrdering.compare(a.diskRead.total, b.diskRead.total, ascending: ascending)
        case .diskWrite: return MeasuredOrdering.compare(a.diskWrite.total, b.diskWrite.total, ascending: ascending)
        case .disk:
            let x = Self.sum(a.diskRead.total, a.diskWrite.total)
            let y = Self.sum(b.diskRead.total, b.diskWrite.total)
            return MeasuredOrdering.compare(x, y, ascending: ascending)
        case .threads: return MeasuredOrdering.compare(a.threads.total, b.threads.total, ascending: ascending)
        case .network: return MeasuredOrdering.compare(a.network.total, b.network.total, ascending: ascending)
        case .gpu: return MeasuredOrdering.compare(a.gpu.total, b.gpu.total, ascending: ascending)
        case .power: return MeasuredOrdering.compare(a.power.total, b.power.total, ascending: ascending)
        case .ports: return PortOrdering.compare(a.ports.ports, b.ports.ports, ascending: ascending)
        case .status, .startTime, .architecture, .path, .cpuTime,
             .networkReceive, .networkSend, .networkReceivedTotal, .networkSentTotal,
             .gpuTime, .idleWakeups, .energy, .realMemory, .virtualMemory, .peakMemory,
             .diskReadTotal, .diskWriteTotal, .parentPID, .processGroup, .nice,
             .preventingSleep, .sandbox, .windowed, .runningThreads,
             .compressedMemory, .machPorts, .powerScore, .packetsIn, .packetsOut, .purgeableMemory:
            // 组按主进程比较；没有主进程时按第一个成员。
            guard let x = a.records.first, let y = b.records.first else {
                return Self.compareStrings(a.displayName, b.displayName, ascending)
            }
            return compare(x, y)
        }
    }

    public func areInIncreasingOrder(_ a: ProcessItem, _ b: ProcessItem) -> Bool {
        let r = compare(a, b)
        if r != .orderedSame { return r == .orderedAscending }
        return Self.tieBreak(a.displayName, a.pid, b.displayName, b.pid)
    }

    /// 排序分段：段内的项排序，组内成员也排序（主进程不特殊对待，与 Windows 一致）。
    public func sort(_ sections: [ProcessSection]) -> [ProcessSection] {
        sections.map { section in
            let items = section.items.map { item -> ProcessItem in
                guard case .group(var g) = item else { return item }
                g.visibleMembers.sort(by: areInIncreasingOrder)
                return .group(g)
            }
            return ProcessSection(category: section.category, items: items.sorted(by: areInIncreasingOrder))
        }
    }

    /// 不按类型分段时，把所有项合成一段再排序。
    public func flatten(_ sections: [ProcessSection]) -> [ProcessItem] {
        let all = sections.flatMap(\.items).map { item -> ProcessItem in
            guard case .group(var g) = item else { return item }
            g.visibleMembers.sort(by: areInIncreasingOrder)
            return .group(g)
        }
        return all.sorted(by: areInIncreasingOrder)
    }

    // MARK: 内部

    static func diskTotal(_ r: ProcessRecord) -> Measured<Double> {
        sum(r.diskReadRate, r.diskWriteRate)
    }

    static func sum(_ a: Measured<Double>, _ b: Measured<Double>) -> Measured<Double> {
        MeasuredSum.sum([a, b]).total
    }

    static func compareValues<T: Comparable>(_ a: T, _ b: T, _ ascending: Bool) -> ComparisonResult {
        if a == b { return .orderedSame }
        return (a < b) == ascending ? .orderedAscending : .orderedDescending
    }

    static func compareStrings(_ a: String, _ b: String, _ ascending: Bool) -> ComparisonResult {
        let r = a.compare(b, options: [.caseInsensitive, .numeric, .diacriticInsensitive])
        if r == .orderedSame || ascending { return r }
        return r == .orderedAscending ? .orderedDescending : .orderedAscending
    }

    static func tieBreak(_ an: String, _ ap: Int32, _ bn: String, _ bp: Int32) -> Bool {
        let r = an.compare(bn, options: [.caseInsensitive, .numeric])
        if r != .orderedSame { return r == .orderedAscending }
        return ap < bp
    }
}
