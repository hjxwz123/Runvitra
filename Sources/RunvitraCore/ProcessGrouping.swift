import Foundation

/// 正在运行的应用（来自 NSWorkspace.runningApplications）。
public struct AppDescriptor: Sendable, Hashable, Identifiable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var bundleIdentifier: String?
    public var name: String
    public var bundlePath: String?
    public var executablePath: String?
    /// activationPolicy == .regular：有程序坞图标、可以有窗口，对应 Windows 的「应用」。
    public var isRegular: Bool

    public init(pid: Int32, bundleIdentifier: String?, name: String, bundlePath: String?, executablePath: String?, isRegular: Bool) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.isRegular = isRegular
    }

    /// 应用历史记录使用的键：优先 Bundle ID，其次包路径。
    public var historyKey: String {
        if let b = bundleIdentifier, !b.isEmpty { return "app:" + b }
        if let p = bundlePath { return "bundle:" + p }
        return "name:" + name
    }
}

public enum ProcessCategory: String, Sendable, CaseIterable, Codable {
    case apps
    case background
    case system

    public var title: String {
        switch self {
        case .apps: return L("应用")
        case .background: return L("后台进程")
        case .system: return L("macOS 系统进程")
        }
    }
}

/// 一个应用及能可靠归属于它的辅助进程。
public struct ProcessGroup: Sendable, Identifiable {
    public var id: String { "app:\(app.pid)" }
    public var app: AppDescriptor
    /// 应用主进程（可能因为竞态暂时缺失）。
    public var main: ProcessRecord?
    /// 归属于该应用的辅助进程。
    public var helpers: [ProcessRecord]
    /// 搜索时可见的成员；不搜索时等于全部成员。
    public var visibleMembers: [ProcessRecord]

    public init(app: AppDescriptor, main: ProcessRecord?, helpers: [ProcessRecord]) {
        self.app = app
        self.main = main
        self.helpers = helpers
        self.visibleMembers = (main.map { [$0] } ?? []) + helpers
    }

    public var members: [ProcessRecord] { (main.map { [$0] } ?? []) + helpers }

    public var cpu: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.cpuCorePercent)) }
    public var memory: MeasuredSum<UInt64> { MeasuredSum.sum(members.map(\.memoryFootprint)) }
    public var diskRead: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.diskReadRate)) }
    public var diskWrite: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.diskWriteRate)) }
    public var threads: MeasuredSum<Int> { MeasuredSum.sum(members.map(\.threadCount)) }
    public var network: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.networkRate)) }
    public var gpu: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.gpuPercent)) }
    public var power: MeasuredSum<Double> { MeasuredSum.sum(members.map(\.activity.cpuPowerMilliwatts)) }
    /// 应用和全部辅助进程监听的端口并集；`missing` 是读不到端口的成员数。
    public var ports: (ports: Measured<ProcessPorts>, missing: Int) { ProcessPorts.merge(members.map(\.activity.ports)) }
}

public enum ProcessItem: Sendable, Identifiable {
    case group(ProcessGroup)
    case single(ProcessRecord)

    public var id: String {
        switch self {
        case .group(let g): return g.id
        case .single(let r): return "proc:\(r.pid):\(r.identity.startMicroseconds)"
        }
    }

    public var displayName: String {
        switch self {
        case .group(let g): return g.app.name
        case .single(let r): return r.name
        }
    }

    public var pid: Int32 {
        switch self {
        case .group(let g): return g.app.pid
        case .single(let r): return r.pid
        }
    }

    public var userName: String {
        switch self {
        case .group(let g): return g.main?.userName ?? g.helpers.first?.userName ?? ""
        case .single(let r): return r.userName
        }
    }

    public var records: [ProcessRecord] {
        switch self {
        case .group(let g): return g.members
        case .single(let r): return [r]
        }
    }

    public var cpu: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.cpu
        case .single(let r): return MeasuredSum(total: r.cpuCorePercent, missingCount: 0)
        }
    }

    public var memory: MeasuredSum<UInt64> {
        switch self {
        case .group(let g): return g.memory
        case .single(let r): return MeasuredSum(total: r.memoryFootprint, missingCount: 0)
        }
    }

    public var diskRead: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.diskRead
        case .single(let r): return MeasuredSum(total: r.diskReadRate, missingCount: 0)
        }
    }

    public var diskWrite: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.diskWrite
        case .single(let r): return MeasuredSum(total: r.diskWriteRate, missingCount: 0)
        }
    }

    public var threads: MeasuredSum<Int> {
        switch self {
        case .group(let g): return g.threads
        case .single(let r): return MeasuredSum(total: r.threadCount, missingCount: 0)
        }
    }

    public var network: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.network
        case .single(let r): return MeasuredSum(total: r.networkRate, missingCount: 0)
        }
    }

    public var gpu: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.gpu
        case .single(let r): return MeasuredSum(total: r.gpuPercent, missingCount: 0)
        }
    }

    public var power: MeasuredSum<Double> {
        switch self {
        case .group(let g): return g.power
        case .single(let r): return MeasuredSum(total: r.activity.cpuPowerMilliwatts, missingCount: 0)
        }
    }

    /// 监听的端口；应用组为全部成员的并集。
    public var ports: (ports: Measured<ProcessPorts>, missing: Int) {
        switch self {
        case .group(let g): return g.ports
        case .single(let r): return (r.activity.ports, 0)
        }
    }
}

public struct ProcessSection: Sendable, Identifiable {
    public var id: ProcessCategory { category }
    public var category: ProcessCategory
    public var items: [ProcessItem]

    public init(category: ProcessCategory, items: [ProcessItem]) {
        self.category = category
        self.items = items
    }

    public var processCount: Int { items.reduce(0) { $0 + $1.records.count } }
}

// MARK: - 路径工具

public enum BundlePath {
    /// 路径中最外层的 .app 包，例如
    /// `/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/Foo Helper`
    /// 返回 `/Applications/Foo.app`。
    public static func outermostAppBundle(of path: String) -> String? {
        guard let r = path.range(of: ".app/") else {
            return path.hasSuffix(".app") ? path : nil
        }
        return String(path[path.startIndex..<path.index(r.lowerBound, offsetBy: 4)])
    }

    /// `child` 是否位于 `bundle` 目录之内（不含 bundle 本身）。
    public static func isInside(_ child: String, bundle: String) -> Bool {
        let prefix = bundle.hasSuffix("/") ? bundle : bundle + "/"
        return child.hasPrefix(prefix) && child.count > prefix.count
    }

    /// 是否为 macOS 自带的系统位置。/usr/local、/opt 等不算。
    public static func isSystemLocation(_ path: String) -> Bool {
        let prefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/usr/lib/", "/sbin/", "/bin/", "/Library/Apple/"]
        return prefixes.contains { path.hasPrefix($0) }
    }
}

// MARK: - 分组

public enum ProcessGrouper {
    /// 系统账号的 uid 上限（macOS 普通用户从 501 开始）。
    public static let firstRegularUID: UInt32 = 501

    /// 把进程分成「应用 / 后台进程 / 系统进程」三段，并把能可靠归属的辅助进程聚到应用下面。
    ///
    /// 只有在以下依据同时成立时才把一个进程当作某个应用的辅助进程：
    /// 1. 它的可执行文件位于该应用的 .app 包之内；
    /// 2. 它与应用主进程属于同一个用户；
    /// 3. 如果同一个包有多个运行实例，必须能通过父进程链确认属于哪一个，否则不聚合。
    /// 应用主进程本身永远不会被聚到别的应用下面。
    public static func group(records: [ProcessRecord], apps: [AppDescriptor]) -> [ProcessSection] {
        let byPID = Dictionary(records.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let appPIDs = Set(apps.map(\.pid))
        let liveApps = apps.filter { byPID[$0.pid] != nil || $0.bundlePath != nil }

        var helpersByApp: [Int32: [ProcessRecord]] = [:]
        var ungrouped: [ProcessRecord] = []

        for record in records where !appPIDs.contains(record.pid) {
            if let owner = owningApp(of: record, apps: liveApps, byPID: byPID) {
                helpersByApp[owner, default: []].append(record)
            } else {
                ungrouped.append(record)
            }
        }

        var sections: [ProcessCategory: [ProcessItem]] = [:]
        for app in liveApps {
            let main = byPID[app.pid]
            let helpers = helpersByApp[app.pid] ?? []
            if main == nil && helpers.isEmpty { continue }
            let group = ProcessGroup(app: app, main: main, helpers: helpers)
            sections[category(of: app), default: []].append(.group(group))
        }
        for record in ungrouped {
            sections[category(of: record), default: []].append(.single(record))
        }

        return ProcessCategory.allCases.compactMap { cat in
            guard let items = sections[cat], !items.isEmpty else { return nil }
            return ProcessSection(category: cat, items: items)
        }
    }

    static func category(of app: AppDescriptor) -> ProcessCategory {
        if app.isRegular { return .apps }
        if let p = app.bundlePath ?? app.executablePath, BundlePath.isSystemLocation(p) { return .system }
        return .background
    }

    static func category(of record: ProcessRecord) -> ProcessCategory {
        if record.pid == 0 || record.pid == 1 { return .system }
        if let path = record.executablePath {
            return BundlePath.isSystemLocation(path) ? .system : .background
        }
        // 路径读不到：系统账号的进程归入系统，其余归入后台。
        return record.uid < firstRegularUID ? .system : .background
    }

    static func owningApp(of record: ProcessRecord, apps: [AppDescriptor], byPID: [Int32: ProcessRecord]) -> Int32? {
        guard let path = record.executablePath else { return nil }
        var candidates: [AppDescriptor] = []
        var bestLength = 0
        for app in apps {
            guard let bundle = app.bundlePath, BundlePath.isInside(path, bundle: bundle) else { continue }
            // 同一用户才聚合。
            if let main = byPID[app.pid], main.uid != record.uid { continue }
            if bundle.count > bestLength {
                bestLength = bundle.count
                candidates = [app]
            } else if bundle.count == bestLength {
                candidates.append(app)
            }
        }
        if candidates.count == 1 { return candidates[0].pid }
        if candidates.count > 1 {
            // 同一个包的多个实例：用父进程链区分。
            let ancestors = ancestorPIDs(of: record, byPID: byPID)
            let matches = candidates.filter { ancestors.contains($0.pid) }
            if matches.count == 1 { return matches[0].pid }
        }
        return nil
    }

    static func ancestorPIDs(of record: ProcessRecord, byPID: [Int32: ProcessRecord]) -> Set<Int32> {
        var result = Set<Int32>()
        var current = record.parentPID
        var depth = 0
        while current > 1, depth < 64, !result.contains(current) {
            result.insert(current)
            guard let parent = byPID[current] else { break }
            current = parent.parentPID
            depth += 1
        }
        return result
    }
}
