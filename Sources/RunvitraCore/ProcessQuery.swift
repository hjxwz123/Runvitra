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
                        let label = g.attributedServices[r.identity]
                        return terms.allSatisfy { t in
                            if termMatchesApp(t, g.app) || ProcessSearch([t]).matches(r) { return true }
                            guard let label, PortSearchTerm.parse(t)?.portOnly != true else { return false }
                            return Self.contains(label, t)
                        }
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
    case realMemory, peakMemory, diskReadTotal, diskWriteTotal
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
        case .path: return comparePaths(a.executablePath, b.executablePath)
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
        case .peakMemory: return MeasuredOrdering.compare(a.activity.peakFootprint, b.activity.peakFootprint, ascending: ascending)
        case .diskReadTotal: return MeasuredOrdering.compare(a.diskReadTotal, b.diskReadTotal, ascending: ascending)
        case .diskWriteTotal: return MeasuredOrdering.compare(a.diskWriteTotal, b.diskWriteTotal, ascending: ascending)
        case .parentPID: return Self.compareValues(a.parentPID, b.parentPID, ascending)
        case .processGroup: return Self.comparePresent(a.activity.processGroupID, b.activity.processGroupID) { Self.compareValues($0, $1, ascending) }
        case .nice: return Self.comparePresent(a.nice, b.nice) { Self.compareValues($0, $1, ascending) }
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

    /// 直接比较和按下标批量排序共用组行取值。保留计数器的整数精度，不转成 Double。
    fileprivate enum ItemColumn {
        case real((ProcessItem) -> Measured<Double>)
        case unsigned((ProcessItem) -> Measured<UInt64>)
        case count((ProcessItem) -> Measured<Int>)
        case ports, name, path, primary
    }

    fileprivate var itemColumn: ItemColumn {
        switch key {
        case .cpu: return .real { $0.total(\.cpuCorePercent) }
        case .cpuTime: return .real { $0.total(\.cpuTimeTotal) }
        case .threads: return .count { $0.total(\.threadCount) }
        case .runningThreads: return .count { $0.total(\.activity.runningThreads) }
        case .idleWakeups: return .real { $0.total(\.activity.idleWakeupsRate) }
        case .memory: return .unsigned { $0.total(\.memoryFootprint) }
        case .realMemory: return .unsigned { $0.total(\.residentMemory) }
        case .peakMemory: return .unsigned { $0.total(\.activity.peakFootprint) }
        case .compressedMemory: return .unsigned { $0.total(\.activity.compressedMemory) }
        case .purgeableMemory: return .unsigned { $0.total(\.activity.purgeableMemory) }
        case .machPorts: return .count { $0.total(\.activity.machPorts) }
        case .powerScore: return .real { $0.total(\.activity.powerScore) }
        case .power: return .real { $0.total(\.activity.cpuPowerMilliwatts) }
        case .energy: return .real { $0.total(\.activity.energyTotalJoules) }
        case .preventingSleep: return .count { $0.flag(\.activity.preventsSleep) }
        case .sandbox: return .count { $0.flag(\.activity.sandboxed) }
        case .windowed: return .count { $0.flag(\.activity.hasWindows) }
        case .diskRead: return .real { $0.total(\.diskReadRate) }
        case .diskWrite: return .real { $0.total(\.diskWriteRate) }
        case .disk: return .real { $0.total(Self.diskTotal) }
        case .diskReadTotal: return .unsigned { $0.total(\.diskReadTotal) }
        case .diskWriteTotal: return .unsigned { $0.total(\.diskWriteTotal) }
        case .network: return .real { $0.total(\.networkRate) }
        case .networkReceive: return .real { $0.total(\.activity.networkReceiveRate) }
        case .networkSend: return .real { $0.total(\.activity.networkSendRate) }
        case .networkReceivedTotal: return .unsigned { $0.total(\.activity.networkReceivedTotal) }
        case .networkSentTotal: return .unsigned { $0.total(\.activity.networkSentTotal) }
        case .packetsIn: return .unsigned { $0.total(\.activity.networkPacketsInTotal) }
        case .packetsOut: return .unsigned { $0.total(\.activity.networkPacketsOutTotal) }
        case .gpu: return .real { $0.total(\.gpuPercent) }
        case .gpuTime: return .real { $0.total(\.activity.gpuTimeTotal) }
        case .ports: return .ports
        case .name: return .name
        case .path: return .path
        case .pid, .user, .status, .startTime, .architecture, .parentPID, .processGroup, .nice: return .primary
        }
    }

    public func compare(_ a: ProcessItem, _ b: ProcessItem) -> ComparisonResult {
        if case .single(let x) = a, case .single(let y) = b { return compare(x, y) }
        switch itemColumn {
        case .real(let read): return MeasuredOrdering.compare(read(a), read(b), ascending: ascending)
        case .unsigned(let read): return MeasuredOrdering.compare(read(a), read(b), ascending: ascending)
        case .count(let read): return MeasuredOrdering.compare(read(a), read(b), ascending: ascending)
        case .ports: return PortOrdering.compare(a.ports.ports, b.ports.ports, ascending: ascending)
        case .name: return Self.compareStrings(a.displayName, b.displayName, ascending)
        case .path: return comparePaths(a.displayPath, b.displayPath)
        case .primary: return Self.comparePresent(a.primary, b.primary, by: compare)
        }
    }

    public func areInIncreasingOrder(_ a: ProcessItem, _ b: ProcessItem) -> Bool {
        let r = compare(a, b)
        if r != .orderedSame { return r == .orderedAscending }
        return Self.tieBreak(a.displayName, a.pid, b.displayName, b.pid)
    }

    /// 排序分段：段内的项排序，组内成员也排序（主进程不特殊对待，与 Windows 一致）。
    public func sort(_ sections: [ProcessSection]) -> [ProcessSection] {
        sections.map { ProcessSection(category: $0.category, items: sortedItems($0.items)) }
    }

    /// 不按类型分段时，把所有项合成一段再排序。
    public func flatten(_ sections: [ProcessSection]) -> [ProcessItem] {
        sortedItems(sections.flatMap(\.items))
    }

    // MARK: 内部

    private func sortedItems(_ items: [ProcessItem]) -> [ProcessItem] {
        var order = ProcessItemOrder()
        return order.indices(for: items, sort: self).map { i in
            guard case .group(var g) = items[i] else { return items[i] }
            g.visibleMembers.sort(by: areInIncreasingOrder)
            return .group(g)
        }
    }

    /// 与进程表的 diskTotalRate 一致：先逐进程确认读写均有值，再汇总整组。
    static func diskTotal(_ r: ProcessRecord) -> Measured<Double> {
        guard let read = r.diskReadRate.value else { return r.diskReadRate }
        return r.diskWriteRate.map { read + $0 }
    }

    private func comparePaths(_ a: String?, _ b: String?) -> ComparisonResult {
        Self.comparePresent(a?.isEmpty == true ? nil : a, b?.isEmpty == true ? nil : b) { Self.compareStrings($0, $1, ascending) }
    }

    private static func comparePresent<T>(_ a: T?, _ b: T?, by compare: (T, T) -> ComparisonResult) -> ComparisonResult {
        switch (a, b) {
        case let (x?, y?): return compare(x, y)
        case (.some, .none): return .orderedAscending
        case (.none, .some): return .orderedDescending
        case (.none, .none): return .orderedSame
        }
    }

    static func compareValues<T: Comparable>(_ a: T, _ b: T, _ ascending: Bool) -> ComparisonResult {
        if a == b { return .orderedSame }
        return (a < b) == ascending ? .orderedAscending : .orderedDescending
    }

    public static func compareStrings(_ a: String, _ b: String, _ ascending: Bool) -> ComparisonResult {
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

private extension ProcessItem {
    /// 只有代表进程是主进程时，表格才优先显示应用包路径。
    var displayPath: String? {
        let process = primary
        if case .group(let g) = self, let main = g.main, main.identity == process?.identity {
            return g.app.bundlePath ?? g.app.executablePath ?? main.executablePath
        }
        return process?.executablePath
    }

    /// 与组行一样始终取全部成员，不受搜索过滤影响。只收集当前列，避免拼接大记录数组。
    func aggregate<V>(_ read: (ProcessRecord) -> Measured<V>, _ combine: ([Measured<V>]) -> Measured<V>) -> Measured<V> {
        switch self {
        case .single(let r): return read(r)
        case .group(let g):
            if g.helpers.isEmpty { return g.main.map(read) ?? .unavailable }
            var values: [Measured<V>] = []
            values.reserveCapacity(g.helpers.count + 1)
            if let main = g.main { values.append(read(main)) }
            for helper in g.helpers { values.append(read(helper)) }
            return combine(values)
        }
    }

    func total<V: AdditiveArithmetic>(_ read: (ProcessRecord) -> Measured<V>) -> Measured<V> {
        aggregate(read) { MeasuredSum.sum($0).total }
    }

    func flag(_ read: (ProcessRecord) -> Measured<Bool>) -> Measured<Int> {
        let flag = aggregate(read) { values in
            if values.contains(.value(true)) { return .value(true) }
            if values.contains(.value(false)) { return .value(false) }
            return values.first ?? .unavailable
        }
        return flag.map { $0 ? 1 : 0 }
    }
}

/// 同一分段内，数值相等的行按名称、PID 排序。只复用这个次序，不缓存资源读数。
public struct ProcessItemOrder {
    private struct NameKey: Equatable {
        let pid: Int32
        let name: String
    }

    private var names: [NameKey] = []
    private var byName: [Int] = []

    public init() {}

    public mutating func indices(for items: [ProcessItem], sort: ProcessSort) -> [Int] {
        guard items.count > 1 else { return Array(items.indices) }
        switch sort.itemColumn {
        case .real(let read): return ordered(items, sort.ascending, read, MeasuredOrdering.compare)
        case .unsigned(let read): return ordered(items, sort.ascending, read, MeasuredOrdering.compare)
        case .count(let read): return ordered(items, sort.ascending, read, MeasuredOrdering.compare)
        case .ports: return ordered(items, sort.ascending, { $0.ports.ports }, PortOrdering.compare)
        case .name, .path, .primary:
            return items.indices.sorted { sort.areInIncreasingOrder(items[$0], items[$1]) }
        }
    }

    private mutating func ordered<V>(_ items: [ProcessItem], _ ascending: Bool, _ read: (ProcessItem) -> V,
                                     _ compare: (V, V, Bool) -> ComparisonResult) -> [Int] {
        if !names.elementsEqual(items, by: { $0.pid == $1.pid && $0.name == $1.displayName }) {
            names = items.map { NameKey(pid: $0.pid, name: $0.displayName) }
            byName = names.indices.sorted {
                let a = names[$0], b = names[$1]
                return ProcessSort.tieBreak(a.name, a.pid, b.name, b.pid)
            }
        }
        // 每个组只汇总一次；稳定排序会保留相同数值的名称次序，升降序都一样。
        let values = items.map(read)
        return byName.sorted { compare(values[$0], values[$1], ascending) == .orderedAscending }
    }
}
