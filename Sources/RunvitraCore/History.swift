import Foundation

/// 一个时间桶内某个应用（或进程）的资源用量累计。
public struct HistoryUsage: Codable, Sendable, Equatable {
    /// CPU 时间，纳秒。
    public var cpuNanos: UInt64
    public var diskReadBytes: UInt64
    public var diskWriteBytes: UInt64
    // 低两位分别表示读/写有实测值，高两位表示有成员未报告。旧文件只有非零值能确认。
    private var diskMeasurements: UInt8?
    var diskFlags: UInt8 {
        get { diskMeasurements ?? ((diskReadBytes > 0 ? 1 : 4) | (diskWriteBytes > 0 ? 2 : 8)) }
        set { diskMeasurements = newValue }
    }
    public var hasDiskRead: Bool { diskFlags & 1 != 0 }
    public var hasDiskWrite: Bool { diskFlags & 2 != 0 }
    public var partialDiskRead: Bool { hasDiskRead && diskFlags & 4 != 0 }
    public var partialDiskWrite: Bool { hasDiskWrite && diskFlags & 8 != 0 }
    /// 该桶内观测到的最大内存占用。
    public var peakMemoryBytes: UInt64
    /// 在采样中被观测到运行的累计秒数。
    public var observedSeconds: Double
    /// 网络收发字节数；nil 表示这段时间没有逐进程网络数据（不支持），不是 0。
    public var networkBytes: UInt64?
    /// 内核统计的能耗（纳焦）；nil 表示不支持。
    public var energyNanojoules: UInt64?

    public init(cpuNanos: UInt64 = 0, diskReadBytes: UInt64? = nil, diskWriteBytes: UInt64? = nil, peakMemoryBytes: UInt64 = 0, observedSeconds: Double = 0, networkBytes: UInt64? = nil, energyNanojoules: UInt64? = nil) {
        self.cpuNanos = cpuNanos
        self.diskReadBytes = diskReadBytes ?? 0
        self.diskWriteBytes = diskWriteBytes ?? 0
        self.diskMeasurements = (diskReadBytes != nil ? 1 : 0) | (diskWriteBytes != nil ? 2 : 0)
        self.peakMemoryBytes = peakMemoryBytes
        self.observedSeconds = observedSeconds
        self.networkBytes = networkBytes
        self.energyNanojoules = energyNanojoules
    }

    public mutating func merge(_ other: HistoryUsage) {
        diskFlags |= other.diskFlags
        cpuNanos &+= other.cpuNanos
        diskReadBytes &+= other.diskReadBytes
        diskWriteBytes &+= other.diskWriteBytes
        peakMemoryBytes = max(peakMemoryBytes, other.peakMemoryBytes)
        observedSeconds += other.observedSeconds
        networkBytes = Self.add(networkBytes, other.networkBytes)
        energyNanojoules = Self.add(energyNanojoules, other.energyNanojoules)
    }

    static func add(_ a: UInt64?, _ b: UInt64?) -> UInt64? {
        switch (a, b) {
        case (nil, nil): return nil
        case (let x?, nil): return x
        case (nil, let y?): return y
        case (let x?, let y?): return x &+ y
        }
    }

    public var cpuSeconds: Double { Double(cpuNanos) / 1_000_000_000 }
}

public struct HistoryLabel: Codable, Sendable, Equatable {
    public var displayName: String
    public var isApp: Bool
    /// 用于显示图标的路径（应用包或可执行文件）。
    public var iconPath: String?

    public init(displayName: String, isApp: Bool, iconPath: String?) {
        self.displayName = displayName
        self.isApp = isApp
        self.iconPath = iconPath
    }
}

public enum HistoryGranularity: String, Codable, Sendable {
    case hour, day

    public var seconds: TimeInterval { self == .hour ? 3600 : 86400 }
}

public struct HistoryBucket: Codable, Sendable, Equatable {
    public var start: Date
    public var granularity: HistoryGranularity
    public var usage: [String: HistoryUsage]

    public init(start: Date, granularity: HistoryGranularity, usage: [String: HistoryUsage] = [:]) {
        self.start = start
        self.granularity = granularity
        self.usage = usage
    }

    public var end: Date { start.addingTimeInterval(granularity.seconds) }
}

/// Runvitra 实际在采集的时间段。
public struct CoverageInterval: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// 一次采样中某个键的增量。
public struct HistoryDelta: Sendable, Equatable {
    public var key: String
    public var label: HistoryLabel
    public var usage: HistoryUsage

    public init(key: String, label: HistoryLabel, usage: HistoryUsage) {
        self.key = key
        self.label = label
        self.usage = usage
    }
}

public struct HistoryRow: Sendable, Equatable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: HistoryLabel
    public var usage: HistoryUsage
}

public enum HistoryRange: String, CaseIterable, Sendable, Codable {
    case lastHour, last24Hours, last7Days, last30Days

    public var title: String {
        switch self {
        case .lastHour: return L("最近 1 小时")
        case .last24Hours: return L("最近 24 小时")
        case .last7Days: return L("最近 7 天")
        case .last30Days: return L("最近 30 天")
        }
    }

    public var duration: TimeInterval {
        switch self {
        case .lastHour: return 3600
        case .last24Hours: return 86400
        case .last7Days: return 7 * 86400
        case .last30Days: return 30 * 86400
        }
    }
}

/// 应用历史记录数据库（本地 JSON）。
///
/// 时间桶：最近 48 小时按小时，更早的合并成按天，超过保留期的删除。
/// 同时记录 Runvitra 实际采集的时间段，界面据此说明数据覆盖范围。
public struct HistoryDatabase: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var createdAt: Date
    public var buckets: [HistoryBucket]
    public var labels: [String: HistoryLabel]
    public var coverage: [CoverageInterval]
    /// 最近见过的应用（「过去 12 小时内的应用」）。旧版本文件没有这个字段，解码为 nil。
    public var recentApps: [String: RecentAppRecord]?
    /// Runvitra 观察正在运行的应用的时间段。窗口关闭、在后台运行时也会观察应用，
    /// 而资源用量只在开启后台记录时才记，所以两者分开记。旧版本文件没有这个字段。
    public var appCoverage: [CoverageInterval]?

    private struct AppInstance: Codable, Sendable, Hashable {
        let key: String
        let pid: Int32
    }

    /// 上一轮实际见到的实例。nil 表示旧文件或尚未观察；空集合表示已观察到全部退出。
    private var activeAppInstances: Set<AppInstance>?
    private var recentHour: RecentHour?

    /// 逐轮索引只是小时桶的辅助数据。索引损坏时仍加载原始小时/天汇总，不能覆盖成空库。
    public static func load(from data: Data) throws -> HistoryDatabase {
        let decoder = JSONDecoder()
        do { return try decoder.decode(Self.self, from: data) }
        catch {
            guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object.removeValue(forKey: "recentHour") != nil else { throw error }
            return try decoder.decode(Self.self, from: JSONSerialization.data(withJSONObject: object))
        }
    }

    public init(createdAt: Date) {
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.buckets = []
        self.labels = [:]
        self.coverage = []
        self.recentApps = [:]
        self.appCoverage = []
        self.recentHour = RecentHour()
    }

    /// 按小时对齐（UTC）。用 UTC 避免夏令时导致桶重叠。
    public static func hourStart(_ date: Date) -> Date {
        let t = floor(date.timeIntervalSince1970 / 3600) * 3600
        return Date(timeIntervalSince1970: t)
    }

    public static func dayStart(_ date: Date) -> Date {
        let t = floor(date.timeIntervalSince1970 / 86400) * 86400
        return Date(timeIntervalSince1970: t)
    }

    /// 记录一次采样的增量。
    /// - Parameters:
    ///   - interval: 本次采样与上一次之间的秒数，用于延长覆盖时间段。
    public mutating func record(_ deltas: [HistoryDelta], at date: Date, interval: TimeInterval, newSegment: Bool = false) {
        if recentHour == nil {
            // 首次升级：只保留尚未过期的旧小时桶副本，避免与后续新增明细重复计入。
            recentHour = RecentHour(legacy: buckets.filter { $0.end > date.addingTimeInterval(-3600) })
        }
        recentHour?.append(deltas, at: date, interval: interval)
        let start = Self.hourStart(date)
        let index: Int
        if let last = buckets.indices.last, buckets[last].start == start, buckets[last].granularity == .hour {
            index = last
        } else if let found = buckets.lastIndex(where: { $0.start == start && $0.granularity == .hour }) {
            index = found
        } else {
            buckets.append(HistoryBucket(start: start, granularity: .hour))
            buckets.sort { $0.start < $1.start }
            index = buckets.firstIndex(where: { $0.start == start && $0.granularity == .hour })!
        }
        for d in deltas {
            buckets[index].usage[d.key, default: HistoryUsage()].merge(d.usage)
            labels[d.key] = d.label
        }
        if newSegment {
            coverage.append(CoverageInterval(start: date.addingTimeInterval(-interval), end: date))
        } else {
            extendCoverage(to: date, interval: interval)
        }
    }

    /// 延长覆盖时间段。与上一段的间隙不超过 2 倍采样间隔（且不超过 30 秒）时视为连续。
    public mutating func extendCoverage(to date: Date, interval: TimeInterval) {
        let tolerance = min(30, max(2, interval * 2))
        if var last = coverage.last, date.timeIntervalSince(last.end) <= tolerance, date >= last.start {
            last.end = max(last.end, date)
            coverage[coverage.count - 1] = last
        } else {
            let begin = date.addingTimeInterval(-min(interval, tolerance))
            coverage.append(CoverageInterval(start: begin, end: date))
        }
    }

    /// 仅清理超出保留期的数据；压缩不改变任何进程的统计总量。
    public mutating func compact(now: Date, retentionDays: Int) {
        let retentionStart = now.addingTimeInterval(-Double(max(1, retentionDays)) * 86400)
        recentHour?.expire(at: now)
        let hourlyCutoff = Self.hourStart(now.addingTimeInterval(-48 * 3600))

        var daily: [Date: HistoryBucket] = [:]
        var kept: [HistoryBucket] = []
        for bucket in buckets {
            if bucket.end <= retentionStart { continue }
            if bucket.granularity == .hour && bucket.start < hourlyCutoff {
                let day = Self.dayStart(bucket.start)
                var target = daily[day] ?? HistoryBucket(start: day, granularity: .day)
                for (k, u) in bucket.usage { target.usage[k, default: HistoryUsage()].merge(u) }
                daily[day] = target
            } else if bucket.granularity == .day {
                var target = daily[bucket.start] ?? HistoryBucket(start: bucket.start, granularity: .day)
                for (k, u) in bucket.usage { target.usage[k, default: HistoryUsage()].merge(u) }
                daily[bucket.start] = target
            } else {
                kept.append(bucket)
            }
        }
        var all = Array(daily.values) + kept
        all.sort { $0.start < $1.start }
        buckets = all

        coverage = coverage.filter { $0.end > retentionStart }
        coverage.sort { $0.start < $1.start }
        var merged: [CoverageInterval] = []
        for c in coverage {
            if var last = merged.last, c.start <= last.end {
                last.end = max(last.end, c.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(c)
            }
        }
        coverage = merged

        var usedKeys = Set<String>()
        for bucket in buckets { usedKeys.formUnion(bucket.usage.keys) }
        labels = labels.filter { usedKeys.contains($0.key) }
    }

    /// 旧数据没有逐轮时刻时，部分落入最近一小时的旧桶不能精确拆分。
    public func hasIncompleteHour(now: Date) -> Bool {
        let from = now.addingTimeInterval(-3600)
        return (recentHour?.legacy ?? buckets).contains { $0.start < from && $0.end > from && !$0.usage.isEmpty }
    }

    /// 最近一小时按真实采样结束时刻，较长范围延用小时/天汇总。
    public func summary(range: HistoryRange, now: Date, appsOnly: Bool) -> [HistoryRow] {
        let totals = usage(last: range.duration, now: now)
        return totals.compactMap { key, usage in
            let label = labels[key] ?? HistoryLabel(displayName: key, isApp: false, iconPath: nil)
            if appsOnly && !label.isApp { return nil }
            return HistoryRow(key: key, label: label, usage: usage)
        }
        .sorted { $0.usage.cpuNanos > $1.usage.cpuNanos }
    }

    /// 某个时间范围内 Runvitra 实际采集了多少秒。
    public func coveredSeconds(range: HistoryRange, now: Date) -> TimeInterval {
        let from = now.addingTimeInterval(-range.duration)
        return coverage.reduce(0) { acc, c in
            let s = max(c.start, from)
            let e = min(c.end, now)
            return acc + max(0, e.timeIntervalSince(s))
        }
    }

    /// 最早的采集时间。
    public var firstCoverageDate: Date? { coverage.first?.start }

    /// 范围内最早的数据桶是否比范围起点更晚（说明该范围内有一部分时间没有数据）。
    public func earliestBucketStart(in range: HistoryRange, now: Date) -> Date? {
        let from = now.addingTimeInterval(-range.duration)
        return buckets.first(where: { $0.end > from })?.start
    }

    public mutating func clear(now: Date) {
        self = HistoryDatabase(createdAt: now)
    }

    // MARK: 过去 12 小时内的应用

    /// 「过去 12 小时内的应用」的时间窗口。
    public static let recentAppsWindow: TimeInterval = 12 * 3600

    /// 记下本轮采样时正在运行的普通应用（有程序坞图标的应用），并删除窗口之外的记录。
    public mutating func observeApps(_ apps: [AppDescriptor], at date: Date, interval: TimeInterval = 1) {
        // 旧记录只有 lastPID；若覆盖时间显示后来还观察过别的轮次，该实例已退出。
        if activeAppInstances == nil, let recentApps {
            let lastObservation = appCoverage?.last?.end
            var previous = Set<AppInstance>()
            for record in recentApps.values where lastObservation == nil || record.lastSeen == lastObservation {
                previous.insert(AppInstance(key: record.key, pid: record.lastPID))
            }
            activeAppInstances = previous
        }

        var spans = appCoverage ?? []
        let tolerance = min(30, max(4, interval * 3))
        if var last = spans.last, date.timeIntervalSince(last.end) <= tolerance, date >= last.start {
            last.end = max(last.end, date)
            spans[spans.count - 1] = last
        } else {
            spans.append(CoverageInterval(start: date, end: date))
        }
        let windowStart = date.addingTimeInterval(-Self.recentAppsWindow)
        appCoverage = spans.filter { $0.end >= windowStart }
        // 全部应用共用一个集合；同轮去重后只计上轮没有的 (历史键, PID)。
        let previous = activeAppInstances ?? []
        var current = Set<AppInstance>(minimumCapacity: previous.count)
        if recentApps == nil { recentApps = [:] }
        for app in apps where app.isRegular {
            let key = app.historyKey
            let instance = AppInstance(key: key, pid: app.pid)
            let firstInSample = current.insert(instance).inserted
            if var r = recentApps?[key] {
                if firstInSample && !previous.contains(instance) { r.launches += 1 }
                r.name = app.name
                r.bundlePath = app.bundlePath ?? r.bundlePath
                r.lastPID = app.pid
                r.lastSeen = max(r.lastSeen, date)
                recentApps?[key] = r
            } else {
                recentApps?[key] = RecentAppRecord(
                    key: key, name: app.name, bundleIdentifier: app.bundleIdentifier, bundlePath: app.bundlePath,
                    firstSeen: date, lastSeen: date, lastPID: app.pid, launches: 1
                )
            }
        }
        activeAppInstances = current
        if recentApps?.values.contains(where: { $0.lastSeen < windowStart }) == true {
            recentApps = recentApps?.filter { $0.value.lastSeen >= windowStart }
        }
    }

    /// 过去 12 小时内见过的应用，最近运行的在前。
    public func recentApps(now: Date) -> [RecentAppRecord] {
        let cutoff = now.addingTimeInterval(-Self.recentAppsWindow)
        return (recentApps ?? [:]).values
            .filter { $0.lastSeen >= cutoff }
            .sorted { ($0.lastSeen, $0.name) > ($1.lastSeen, $1.name) }
    }

    /// 最近 `duration` 秒内 Runvitra 观察正在运行的应用的总时长（「过去 12 小时内的应用」用）。
    /// 没有应用观察记录的旧文件退回到资源记录的覆盖时间。
    public func appsCoveredSeconds(last duration: TimeInterval, now: Date) -> TimeInterval {
        guard let spans = appCoverage, !spans.isEmpty else { return coveredSeconds(last: duration, now: now) }
        let from = now.addingTimeInterval(-duration)
        return spans.reduce(0) { acc, c in
            acc + max(0, min(c.end, now).timeIntervalSince(max(c.start, from)))
        }
    }

    /// 最近 `duration` 秒内 Runvitra 实际采集了多少秒。
    public func coveredSeconds(last duration: TimeInterval, now: Date) -> TimeInterval {
        let from = now.addingTimeInterval(-duration)
        return coverage.reduce(0) { acc, c in
            acc + max(0, min(c.end, now).timeIntervalSince(max(c.start, from)))
        }
    }

    /// 资源查询与页面汇总共享同一时间范围。
    public func usage(last duration: TimeInterval, now: Date) -> [String: HistoryUsage] {
        if duration == HistoryRange.lastHour.duration { return (recentHour ?? RecentHour(legacy: buckets)).usage(at: now) }
        let from = now.addingTimeInterval(-duration)
        var totals: [String: HistoryUsage] = [:]
        for bucket in buckets where bucket.end > from && bucket.start <= now {
            if bucket.start < from && !coverage.contains(where: { $0.end > from && $0.start < bucket.end }) { continue }
            for (k, u) in bucket.usage { totals[k, default: HistoryUsage()].merge(u) }
        }
        return totals
    }
}

/// Runvitra 在运行期间见过的一个应用。
public struct RecentAppRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { key }
    /// 与应用历史记录相同的键（Bundle ID 或包路径）。
    public var key: String
    public var name: String
    public var bundleIdentifier: String?
    public var bundlePath: String?
    /// 窗口内第一次 / 最后一次见到它在运行。
    public var firstSeen: Date
    public var lastSeen: Date
    public var lastPID: Int32
    /// Runvitra 看到的启动次数（同一应用的每个 PID 从未见到变为在运行时各计一次）。
    public var launches: Int

    public init(key: String, name: String, bundleIdentifier: String?, bundlePath: String?, firstSeen: Date, lastSeen: Date, lastPID: Int32, launches: Int) {
        self.key = key
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.lastPID = lastPID
        self.launches = launches
    }
}

/// 记录与实时显示使用不同边界。暂停历史不重置实时计数，也不把跨边界的增量计入历史。
/// 异步来源首次返回的可能是缓存；必须等到同一记录区间内的两份不同读数。
public struct HistoryWindow: Sendable {
    public struct Interval: Sendable {
        public let newSegment: Bool
        public let includeNetwork: Bool
        public let includeTopCPU: Bool
    }

    private let start: TimeInterval
    private var previous: TimeInterval?
    private var network: TimeInterval?
    private var top: TimeInterval?
    private var newSegment = true

    public init(start: TimeInterval) { self.start = start }

    public mutating func advance(at time: TimeInterval, networkTime: TimeInterval?, topTime: TimeInterval?) -> Interval? {
        guard time >= start, previous.map({ time > $0 }) ?? true else { return nil }
        let includeNetwork = networkTime.map { $0 > (network ?? .infinity) } ?? false
        let includeTop = topTime.map { $0 > (top ?? .infinity) } ?? false
        if let networkTime, networkTime >= start { network = max(networkTime, network ?? start) }
        if let topTime, topTime >= start { top = max(topTime, top ?? start) }
        defer { previous = time }
        guard previous != nil else { return nil }
        defer { newSegment = false }
        return Interval(newSegment: newSegment, includeNetwork: includeNetwork, includeTopCPU: includeTop)
    }
}

/// 从分组后的进程生成历史增量：应用按组合计，其余进程按可执行文件路径（或名称）合计。
public enum HistoryDeltaBuilder {
    public static func deltas(from sections: [ProcessSection], interval: TimeInterval,
                              window: HistoryWindow.Interval? = nil) -> [HistoryDelta] {
        // 保留首见顺序：省去字典转数组，同时让分钟索引可省略连续的键编号。
        let capacity = sections.reduce(0) { $0 + $1.items.count }
        var positions: [String: Int] = [:]
        positions.reserveCapacity(capacity)
        var result: [HistoryDelta] = []
        result.reserveCapacity(capacity)
        func add(key: String, label: HistoryLabel, records: [ProcessRecord]) {
            var usage = HistoryUsage()
            var memory: UInt64 = 0
            var any = false
            for r in records {
                if let d = r.cpuDeltaNanos, window?.includeTopCPU != false || !r.topFilledFields.contains(.cpuTime) {
                    usage.cpuNanos &+= d; any = true
                }
                if let d = r.diskReadDelta { usage.diskReadBytes &+= d; usage.diskFlags |= 1; any = true }
                else if r.diskReadTotal.value == nil { usage.diskFlags |= 4 }
                if let d = r.diskWriteDelta { usage.diskWriteBytes &+= d; usage.diskFlags |= 2; any = true }
                else if r.diskWriteTotal.value == nil { usage.diskFlags |= 8 }
                if let m = r.memoryFootprint.value { memory &+= m; any = true }
                if let d = r.networkDelta, window?.includeNetwork != false { usage.networkBytes = (usage.networkBytes ?? 0) &+ d; any = true }
                if let d = r.energyDeltaNanojoules { usage.energyNanojoules = (usage.energyNanojoules ?? 0) &+ d; any = true }
            }
            guard any else { return }
            usage.peakMemoryBytes = memory
            usage.observedSeconds = interval
            if let index = positions[key] {
                var existing = result[index]
                existing.usage.diskFlags |= usage.diskFlags
                existing.usage.cpuNanos &+= usage.cpuNanos
                existing.usage.diskReadBytes &+= usage.diskReadBytes
                existing.usage.diskWriteBytes &+= usage.diskWriteBytes
                existing.usage.peakMemoryBytes &+= usage.peakMemoryBytes
                existing.usage.networkBytes = HistoryUsage.add(existing.usage.networkBytes, usage.networkBytes)
                existing.usage.energyNanojoules = HistoryUsage.add(existing.usage.energyNanojoules, usage.energyNanojoules)
                result[index] = existing
            } else {
                positions[key] = result.count
                result.append(HistoryDelta(key: key, label: label, usage: usage))
            }
        }
        for section in sections {
            for item in section.items {
                switch item {
                case .group(let g):
                    add(key: g.app.historyKey,
                        label: HistoryLabel(displayName: g.app.name, isApp: true, iconPath: g.app.bundlePath ?? g.app.executablePath),
                        records: g.members)
                case .single(let r):
                    let key = r.executablePath.map { "path:" + $0 } ?? "name:" + r.name
                    add(key: key, label: HistoryLabel(displayName: r.name, isApp: false, iconPath: r.executablePath), records: [r])
                }
            }
        }
        return result
    }
}
