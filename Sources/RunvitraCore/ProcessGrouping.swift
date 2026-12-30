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
    /// 表头的 PID、行身份和操作目标必须来自同一个可见成员。辅助进程表头与展开的子行分开标识。
    public var id: String { rowID(for: primary) }

    private func rowID(for record: ProcessRecord?) -> String {
        guard let record else { return "empty" } // 空组不生成表格行，也没有操作目标。
        let prefix = record.identity == main?.identity ? "app" : "helper"
        return "\(prefix):\(record.pid):\(record.identity.startMicroseconds)"
    }

    /// 筛选、搜索不改变展开状态（包括「展开所有应用」），但不能把这个键用作操作目标。
    fileprivate var originalID: String?
    public var expansionID: String {
        originalID ?? rowID(for: main ?? helpers.min { $0.pid < $1.pid })
    }

    public var app: AppDescriptor
    /// 应用主进程（可能因为竞态暂时缺失）。
    public var main: ProcessRecord?
    /// 归属于该应用的辅助进程。
    public var helpers: [ProcessRecord]
    /// 系统代宿主运行的 WebKit 服务。参与统计和展示，不作为应用组的控制目标。
    public fileprivate(set) var attributedServices: [ProcessIdentity: String] = [:]
    /// 搜索时可见的成员；不搜索时等于全部成员。
    public var visibleMembers: [ProcessRecord]

    public init(app: AppDescriptor, main: ProcessRecord?, helpers: [ProcessRecord]) {
        self.app = app
        self.main = main
        self.helpers = helpers
        self.visibleMembers = (main.map { [$0] } ?? []) + helpers
    }

    public var members: [ProcessRecord] { (main.map { [$0] } ?? []) + helpers }

    public var primary: ProcessRecord? {
        if let main, visibleMembers.contains(where: { $0.identity == main.identity }) { return main }
        // 只剩服务时仍显示实际 PID，但不能让服务抢占包内辅助进程的操作位置。
        if !attributedServices.isEmpty,
           let helper = visibleMembers.lazy.filter({ attributedServices[$0.identity] == nil }).min(by: { $0.pid < $1.pid }) {
            return helper
        }
        // 成员排序不应改变表头指代的辅助进程。
        return visibleMembers.min { $0.pid < $1.pid }
    }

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

    public var primary: ProcessRecord? {
        switch self {
        case .group(let g): return g.primary
        case .single(let r): return r
        }
    }

    public var pid: Int32 {
        switch self {
        case .group(let g): return g.primary?.pid ?? -1
        case .single(let r): return r.pid
        }
    }

    public var userName: String {
        switch self {
        case .group(let g): return g.primary?.userName ?? ""
        case .single(let r): return r.userName
        }
    }

    /// 搜索结果只列出匹配的进程，代表进程在前。资源汇总仍按组的 members 计算。
    public var records: [ProcessRecord] {
        switch self {
        case .group(let g):
            guard let primary = g.primary, primary.identity != g.visibleMembers.first?.identity else { return g.visibleMembers }
            return [primary] + g.visibleMembers.filter { $0.identity != primary.identity }
        case .single(let r): return [r]
        }
    }

    /// 组行只控制主进程和包内辅助进程。用户明确选择的子行仍是独立的 .single。
    public var controlTarget: ProcessRecord? {
        guard let primary else { return nil }
        if case .group(let g) = self, g.attributedServices[primary.identity] != nil { return nil }
        return primary
    }

    /// 用操作发起时的行快照限定范围，绝不按 PID 重新查组。代表进程已退出时整行失效。
    public func terminationRecords(for kind: TerminationKind, in index: ProcessRecordIndex) -> [ProcessRecord] {
        guard let primary = controlTarget, let current = index[primary.identity] else { return [] }
        guard kind == .forceKill, case .group(let group) = self else { return [current] }
        return [current] + group.visibleMembers.compactMap { member in
            guard member.identity != current.identity, group.attributedServices[member.identity] == nil else { return nil }
            return index[member.identity]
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

    public var processCount: Int {
        items.reduce(0) { count, item in
            switch item {
            case .single: return count + 1
            case .group(let group): return count + group.visibleMembers.count
            }
        }
    }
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

/// 共用快照的数组存储，字典只保存下标。按身份查询时仍核对启动时间。
public struct ProcessRecordIndex: Sendable {
    fileprivate let records: [ProcessRecord]
    private let positions: [Int32: Int]

    public init(_ records: [ProcessRecord]) {
        self.records = records
        var positions: [Int32: Int] = [:]
        positions.reserveCapacity(records.count)
        for i in records.indices.reversed() { positions[records[i].pid] = i }
        self.positions = positions
    }

    public subscript(pid: Int32) -> ProcessRecord? {
        positions[pid].map { records[$0] }
    }

    public subscript(identity: ProcessIdentity) -> ProcessRecord? {
        guard let row = self[identity.pid], row.identity == identity else { return nil }
        return row
    }

    /// PPID 不带启动时间。与进程树一致，晚于子进程启动的同号进程不可能是其父进程。
    public func parent(of child: ProcessRecord) -> ProcessRecord? {
        guard child.parentPID != child.pid, let parent = self[child.parentPID],
              parent.identity.startMicroseconds <= child.identity.startMicroseconds else { return nil }
        return parent
    }
}

public enum ProcessGrouper {
    /// 系统账号的 uid 上限（macOS 普通用户从 501 开始）。
    public static let firstRegularUID: UInt32 = 501

    /// 把进程分成「应用 / 后台进程 / 系统进程」三段，并把能可靠归属的辅助进程聚到应用下面。
    ///
    /// 包内辅助进程须满足以下条件：
    /// 1. 它的可执行文件位于该应用的 .app 包之内；
    /// 2. 它与应用主进程属于同一个用户；
    /// 3. 如果同一个包有多个运行实例，必须能通过父进程链确认属于哪一个，否则不聚合。
    /// 例外只限系统 WebKit XPC 服务：需在同一轮拿到系统报告的宿主身份，并在这里复核。
    public static func group(records: [ProcessRecord], apps: [AppDescriptor],
                             webKitHosts: [ProcessIdentity: ProcessIdentity] = [:]) -> [ProcessSection] {
        group(index: ProcessRecordIndex(records), apps: apps, webKitHosts: webKitHosts)
    }

    public static func group(index byPID: ProcessRecordIndex, apps: [AppDescriptor],
                             webKitHosts: [ProcessIdentity: ProcessIdentity] = [:]) -> [ProcessSection] {
        let records = byPID.records
        var owners: [Int32: Int32] = [:]
        var services: [Int32: [ProcessIdentity: String]] = [:]
        if !webKitHosts.isEmpty {
            let descriptors = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            for (child, host) in webKitHosts {
                guard host.pid > 1, child.pid > 1, host.pid != child.pid,
                      host.startMicroseconds > 0, host.startMicroseconds <= child.startMicroseconds,
                      let service = byPID[child], let main = byPID[host], service.uid == main.uid,
                      let id = webKitServiceID(for: service.executablePath),
                      let app = descriptors[host.pid], app.isRegular,
                      let executable = app.executablePath, executable == main.executablePath else { continue }
                // 命令行启动的应用可能继承启动器的责任 PID。用系统给服务的标签交叉核对，
                // 绝不反过来根据名称猜 PID。没有登记、名称冲突或证据不足时仍单列。
                guard let descriptor = descriptors[child.pid], !descriptor.isRegular,
                      descriptor.bundleIdentifier == id, descriptor.name != id,
                      confirmsHost(app.name, in: descriptor.name) else { continue }
                owners[child.pid] = host.pid
                services[host.pid, default: [:]][child] = descriptor.name
            }
        }
        let appPIDs = Set(apps.map(\.pid))
        let liveApps = apps.filter { owners[$0.pid] == nil && (byPID[$0.pid] != nil || $0.bundlePath != nil) }
        // 一轮只索引一次应用包。保留目录分隔符，避免把 Foo.appx 误归到 Foo.app。
        var bundles: [Substring: [Int32]] = [:]
        for app in liveApps {
            guard let path = app.bundlePath else { continue }
            let directory = path.hasSuffix("/") ? path : path + "/"
            bundles[directory[...], default: []].append(app.pid)
        }

        var helpersByApp: [Int32: [ProcessRecord]] = [:]
        var ungrouped: [ProcessRecord] = []

        for record in records {
            if let host = owners[record.pid] {
                helpersByApp[host, default: []].append(record)
            } else if appPIDs.contains(record.pid) {
                continue
            } else if let owner = owningApp(of: record, bundles: bundles, byPID: byPID) {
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
            var group = ProcessGroup(app: app, main: main, helpers: helpers)
            if let names = services[app.pid] { group.attributedServices = names }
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

    /// 在完整快照确定归属后再筛选，避免丢掉主进程或祖先后把辅助进程错归到其他实例。
    public static func filter(_ sections: [ProcessSection], including passes: (ProcessRecord) -> Bool) -> [ProcessSection] {
        sections.compactMap { section in
            let items = section.items.compactMap { item -> ProcessItem? in
                switch item {
                case .single(let record): return passes(record) ? item : nil
                case .group(let group):
                    let visible = group.visibleMembers.filter(passes)
                    guard !visible.isEmpty else { return nil }
                    if visible.count == group.visibleMembers.count { return item }
                    let main = visible.first { $0.identity == group.main?.identity }
                    let helpers = visible.filter { $0.identity != main?.identity }
                    var filtered = ProcessGroup(app: group.app, main: main, helpers: helpers)
                    filtered.originalID = group.expansionID
                    filtered.attributedServices = group.attributedServices
                    return .group(filtered)
                }
            }
            return items.isEmpty ? nil : ProcessSection(category: section.category, items: items)
        }
    }

    private static func confirmsHost(_ name: String, in label: String) -> Bool {
        guard !name.isEmpty else { return false }
        // WebKit 会按系统语言生成例如「Foo Networking」和「“Foo”网页内容」。
        // 先剥离已知角色，避免把 Foo Pro 的服务记到同名开头的启动器 Foo。
        for role in [" Web Content", " Graphics and Media", " Networking", "网页内容", "图形和媒体", "网络连接"]
            where label.hasSuffix(role) {
            let prefix = label.dropLast(role.count).trimmingCharacters(in: .whitespaces)
            return prefix == name || prefix == "“\(name)”" || prefix == "\"\(name)\""
        }
        // 其他语言只接受完整、独立的名称，无法确认的服务保留在原分组。
        guard let range = label.range(of: name) else { return false }
        let before = label[..<range.lowerBound].last
        let after = label[range.upperBound...].first
        return [before, after].allSatisfy { $0.map { $0.isWhitespace || $0.isPunctuation } ?? true }
    }

    /// 只接受系统 WebKit 框架中的确切 XPC 路径，不能按进程名、应用名前缀或 PPID 猜测。
    private static let webKitPaths: [String: String] = {
        var result: [String: String] = [:]
        for root in ["", "/System/Volumes/Preboot/Cryptexes/OS", "/System/Volumes/Preboot/Cryptexes/Incoming/OS"] {
            let directory = root + "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
            for kind in ["WebContent", "WebContent.EnhancedSecurity", "GPU", "Networking"] {
                let executable = "com.apple.WebKit." + kind
                let path = directory + executable + ".xpc/Contents/MacOS/" + executable
                result[path] = kind == "WebContent.EnhancedSecurity" ? "com.apple.WebKit.WebContent" : executable
            }
        }
        return result
    }()

    public static func webKitServiceID(for executablePath: String?) -> String? {
        guard let executablePath else { return nil }
        return webKitPaths[executablePath]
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

    private static func owningApp(of record: ProcessRecord, bundles: [Substring: [Int32]], byPID: ProcessRecordIndex) -> Int32? {
        guard let path = record.executablePath, !bundles.isEmpty else { return nil }
        // 从最近的目录开始，内层包优先；若同一个包的多个实例有歧义，不退回外层包。
        var remaining = path.dropLast()
        while let slash = remaining.lastIndex(of: "/") {
            let directory = remaining[...slash]
            remaining = remaining[..<slash]
            guard let pids = bundles[directory] else { continue }
            let candidates = pids.filter { pid in
                guard let main = byPID[pid] else { return true }
                return main.uid == record.uid
            }
            if candidates.isEmpty { continue }
            // 不能先按启动时间删掉候选再把多实例当作单实例：剩下的实例不一定就是父进程。
            if candidates.count == 1 {
                let pid = candidates[0]
                if let main = byPID[pid], main.identity.startMicroseconds > record.identity.startMicroseconds { return nil }
                return pid
            }
            let ancestors = ancestorPIDs(of: record, byPID: byPID)
            let matches = candidates.filter { ancestors.contains($0) }
            return matches.count == 1 ? matches[0] : nil
        }
        return nil
    }

    static func ancestorPIDs(of record: ProcessRecord, byPID: ProcessRecordIndex) -> Set<Int32> {
        var result = Set<Int32>()
        var child = record
        while child.parentPID > 1, result.count < 64, let parent = byPID.parent(of: child),
              parent.pid != record.pid, result.insert(parent.pid).inserted {
            child = parent
        }
        return result
    }
}
