import AppKit
import Combine
import Foundation
import RunvitraCore
import RunvitraMac
import UserNotifications

// MARK: - 进程快照

@MainActor
final class ProcessStore: ObservableObject {
    /// 最近一轮采样。变化只在 `publishes` 为真（有人在看主窗口）时通知界面：
    /// 窗口关闭或被挡住时，SwiftUI 仍保留着这些视图，每次采样都通知会白白重绘整张进程表。
    private(set) var result: SamplingResult?

    /// 是否把数据变化通知界面。从假变真时补发一次，界面立即显示最新数据。
    var publishes = true {
        didSet { if publishes && !oldValue { objectWillChange.send() } }
    }
    /// 分组后的完整快照（未搜索、未排序）。
    private(set) var sections: [ProcessSection] = []
    private(set) var recordIndex = ProcessRecordIndex([])
    private(set) var appPIDs: Set<Int32> = []
    /// 每个进程最近的 CPU 占用（单核 = 100，最多 100），用于表格里的趋势小图。
    private(set) var trends: [ProcessIdentity: [UInt8]] = [:]
    static let trendCapacity = 30
    let logicalCores: Int

    init(logicalCores: Int) {
        self.logicalCores = max(1, logicalCores)
    }

    func update(_ r: SamplingResult) {
        if publishes { objectWillChange.send() }
        recordIndex = ProcessRecordIndex(r.processes)
        sections = ProcessGrouper.group(index: recordIndex, apps: r.apps, webKitHosts: r.webKitHosts)
        var nextTrends: [ProcessIdentity: [UInt8]] = [:]
        nextTrends.reserveCapacity(r.processes.count)
        for p in r.processes {
            var t = trends[p.identity] ?? []
            if let v = p.cpuCorePercent.value {
                t.append(UInt8(min(100, max(0, v.rounded()))))
                if t.count > Self.trendCapacity { t.removeFirst(t.count - Self.trendCapacity) }
            }
            nextTrends[p.identity] = t
        }
        trends = nextTrends
        appPIDs = Set(r.apps.map(\.pid))
        result = r
    }

    var processCount: Int { result?.processes.count ?? 0 }

    var deniedCount: Int { result?.processes.filter(\.hasDeniedMetrics).count ?? 0 }
    /// CPU / 内存等由系统 top 工具补上的进程数。
    var topFilledCount: Int { result?.processes.filter { !$0.topFilledFields.isEmpty }.count ?? 0 }

    func group(appPID: Int32) -> ProcessGroup? {
        for section in sections {
            for item in section.items {
                if case .group(let g) = item, g.app.pid == appPID { return g }
            }
        }
        return nil
    }
}

// MARK: - 性能历史

enum PerfDevice: Hashable, Identifiable {
    case cpu
    case memory
    case disk(String)
    case network(String)
    case gpu(String)
    /// 风扇与温度（有 SMC 时）。
    case thermal
    /// 内容缓存。
    case cache

    var id: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memory"
        case .disk(let d): return "disk:" + d
        case .network(let n): return "net:" + n
        case .gpu(let g): return "gpu:" + g
        case .thermal: return "thermal"
        case .cache: return "cache"
        }
    }
}

/// 只在能耗面板可见时请求；多个自适应布局共享一次后台查询。
@MainActor
final class BatteryHealthStore: ObservableObject {
    @Published private(set) var report: BatteryHealthReport?
    private var nextRead = Date.distantPast

    func refreshIfNeeded() {
        guard Date() >= nextRead else { return }
        nextRead = .distantFuture
        Task { [weak self] in
            let value = await Task.detached(priority: .utility) { PowerSources.healthReport() }.value
            guard let self else { return }
            // 失败时保留已有读数，稍后再试，不在每次刷新时启动系统工具。
            self.nextRead = Date().addingTimeInterval(value == nil ? 600 : 6 * 3600)
            if let value, value != self.report { self.report = value }
        }
    }
}

@MainActor
final class PerformanceStore: ObservableObject {
    static let capacity = 60
    let batteryHealth = BatteryHealthStore()

    // 这些属性的变化只在 `publishes` 为真时通知界面（主窗口或浮动窗口在屏幕上）；菜单栏图标和面板各有自己的刷新信号。
    private(set) var system: SystemMetrics = .empty
    private(set) var volumes: [VolumeInfo] = []
    private(set) var processCount = 0

    var publishes = true {
        didSet { if publishes && !oldValue { objectWillChange.send() } }
    }

    private(set) var cpu = TimeSeries<Double?>(capacity: capacity)
    private(set) var cpuSystem = TimeSeries<Double?>(capacity: capacity)
    private(set) var perCore: [TimeSeries<Double?>] = []
    private(set) var memory = TimeSeries<Double?>(capacity: capacity)
    private(set) var diskRead: [String: TimeSeries<Double?>] = [:]
    private(set) var diskWrite: [String: TimeSeries<Double?>] = [:]
    private(set) var netReceive: [String: TimeSeries<Double?>] = [:]
    private(set) var netSend: [String: TimeSeries<Double?>] = [:]
    private(set) var gpuUtilization: [String: TimeSeries<Double?>] = [:]
    // 活动监视器底部面板使用的整机合计曲线。
    private(set) var cpuUser = TimeSeries<Double?>(capacity: capacity)
    private(set) var memoryPressure = TimeSeries<Double?>(capacity: capacity)
    private(set) var memoryPressureLevel = TimeSeries<MemoryPressure?>(capacity: capacity)
    private(set) var diskReadTotal = TimeSeries<Double?>(capacity: capacity)
    private(set) var diskWriteTotal = TimeSeries<Double?>(capacity: capacity)
    private(set) var diskReadOps = TimeSeries<Double?>(capacity: capacity)
    private(set) var diskWriteOps = TimeSeries<Double?>(capacity: capacity)
    private(set) var netReceiveTotal = TimeSeries<Double?>(capacity: capacity)
    private(set) var netSendTotal = TimeSeries<Double?>(capacity: capacity)
    private(set) var netPacketsIn = TimeSeries<Double?>(capacity: capacity)
    private(set) var netPacketsOut = TimeSeries<Double?>(capacity: capacity)
    private(set) var processPower = TimeSeries<Double?>(capacity: capacity)
    private(set) var batteryCharge = TimeSeries<Double?>(capacity: capacity)
    /// 可读进程的线程合计与读不到的进程数。
    private(set) var threadTotal: MeasuredSum<Int> = MeasuredSum(total: .pending, missingCount: 0)
    private(set) var powerTotal: MeasuredSum<Double> = MeasuredSum(total: .pending, missingCount: 0)
    private var timestamps = SampleTimeline(capacity: capacity)
    private(set) var axis = SampleTimeline(capacity: capacity).axis()
    var sidebarAxis: SampleTimeline.Axis { timestamps.axis(limit: 40) }
    private var lastVolumeRefresh: Date?

    let cpuInfo: CPUInfo

    init() {
        cpuInfo = SystemSampler.cpuInfo()
    }

    func append(_ m: SystemMetrics, sampledAt: TimeInterval, processCount: Int) {
        if publishes { objectWillChange.send() }
        timestamps.append(sampledAt)
        axis = timestamps.axis()
        cpu.append(m.cpu.value.map { $0.busy * 100 })
        cpuSystem.append(m.cpu.value.map { $0.system * 100 })
        if perCore.count != m.perCore.count && !m.perCore.isEmpty {
            perCore = m.perCore.map { _ in TimeSeries<Double?>(capacity: Self.capacity) }
        }
        for i in perCore.indices {
            perCore[i].append(i < m.perCore.count ? m.perCore[i].busy * 100 : nil)
        }
        memory.append(m.memory.value.map { $0.usedFraction * 100 })
        // 某一轮设备缺席要留下空点，重新接入时不能把旧值移到新时间上。
        for id in diskRead.keys where !m.disks.contains(where: { $0.id == id }) {
            diskRead[id]?.append(nil); diskWrite[id]?.append(nil)
        }
        for id in netReceive.keys where !m.interfaces.contains(where: { $0.id == id }) {
            netReceive[id]?.append(nil); netSend[id]?.append(nil)
        }
        for id in gpuUtilization.keys where !m.gpus.contains(where: { $0.id == id }) {
            gpuUtilization[id]?.append(nil)
        }
        for d in m.disks {
            diskRead[d.id, default: TimeSeries(capacity: Self.capacity)].append(d.readRate.value)
            diskWrite[d.id, default: TimeSeries(capacity: Self.capacity)].append(d.writeRate.value)
        }
        for n in m.interfaces {
            netReceive[n.id, default: TimeSeries(capacity: Self.capacity)].append(n.receiveRate.value)
            netSend[n.id, default: TimeSeries(capacity: Self.capacity)].append(n.sendRate.value)
        }
        for g in m.gpus {
            gpuUtilization[g.id, default: TimeSeries(capacity: Self.capacity)].append(g.utilization.value)
        }
        cpuUser.append(m.cpu.value.map { ($0.user + $0.nice) * 100 })
        memoryPressure.append(m.memory.value.map { $0.usedFraction * 100 })
        memoryPressureLevel.append(m.memory.value?.pressure.value)
        diskReadTotal.append(m.totalDiskReadRate.value)
        diskWriteTotal.append(m.totalDiskWriteRate.value)
        diskReadOps.append(m.totalDiskReadOpsRate.value)
        diskWriteOps.append(m.totalDiskWriteOpsRate.value)
        netReceiveTotal.append(m.totalReceiveRate.value)
        netSendTotal.append(m.totalSendRate.value)
        netPacketsIn.append(m.totalReceivePacketRate.value)
        netPacketsOut.append(m.totalSendPacketRate.value)
        batteryCharge.append(m.battery.value?.chargePercent)
        self.processCount = processCount
        system = m
        if lastVolumeRefresh == nil || Date().timeIntervalSince(lastVolumeRefresh!) > 30 {
            refreshVolumes()
        }
    }

    func refreshVolumes() {
        lastVolumeRefresh = Date()
        Task.detached(priority: .utility) {
            let list = DiskSampler.volumes()
            await MainActor.run { [weak self] in
                guard let self, self.volumes != list else { return }
                if self.publishes { self.objectWillChange.send() }
                self.volumes = list
            }
        }
    }

    /// 侧栏中显示的设备。网络只列出系统网络设置里登记且启用（或有流量）的接口，
    /// 以及最近一分钟有流量的其他接口（例如 VPN 隧道）。
    var devices: [PerfDevice] {
        var list: [PerfDevice] = [.cpu, .memory]
        list += system.disks.map { .disk($0.id) }
        for n in system.interfaces where n.counters.kind != .loopback {
            let c = n.counters
            let recent = (netReceive[n.id]?.maximum ?? 0) + (netSend[n.id]?.maximum ?? 0) > 0
            if (c.isConfigured && (c.isUp || c.bytesIn &+ c.bytesOut > 0)) || (!c.isConfigured && c.isUp && recent) {
                list.append(.network(n.id))
            }
        }
        list += system.gpus.map { .gpu($0.id) }
        return list
    }

    /// 两条曲线逐点相加（任一边有值即计入）。
    nonisolated static func sum(_ a: [Double?]?, _ b: [Double?]?) -> [Double?] {
        let x = a ?? [], y = b ?? []
        let n = max(x.count, y.count)
        return (0..<n).map { i in
            let p = i < x.count ? x[i] : nil
            let q = i < y.count ? y[i] : nil
            if p == nil && q == nil { return nil }
            return (p ?? 0) + (q ?? 0)
        }
    }

    /// 由进程列表得到的合计（线程、CPU 功耗）。只包含能读取的进程，读不到的单独计数。
    /// records 为 nil：这一轮没有采逐进程数据（后台），曲线记一个空点，保持和整机曲线对齐。
    func appendProcessTotals(_ records: [ProcessRecord]?) {
        guard let records else {
            processPower.append(nil)
            return
        }
        threadTotal = MeasuredSum.sum(records.map(\.threadCount))
        let power = MeasuredSum.sum(records.map(\.activity.cpuPowerMilliwatts))
        powerTotal = power
        processPower.append(power.total.value)
    }

    func reset() {
        objectWillChange.send()
        timestamps.removeAll(); axis = timestamps.axis()
        cpu.removeAll(); cpuSystem.removeAll(); memory.removeAll()
        perCore = []
        diskRead = [:]; diskWrite = [:]; netReceive = [:]; netSend = [:]; gpuUtilization = [:]
        cpuUser.removeAll(); memoryPressure.removeAll(); memoryPressureLevel.removeAll()
        diskReadTotal.removeAll(); diskWriteTotal.removeAll(); diskReadOps.removeAll(); diskWriteOps.removeAll()
        netReceiveTotal.removeAll(); netSendTotal.removeAll(); netPacketsIn.removeAll(); netPacketsOut.removeAll()
        processPower.removeAll(); batteryCharge.removeAll()
    }

    /// 只清空 CPU 曲线（活动监视器「清除 CPU 历史记录」）。
    func clearCPUHistory() {
        cpu.removeAll(); cpuSystem.removeAll(); cpuUser.removeAll()
        for i in perCore.indices { perCore[i].removeAll() }
        objectWillChange.send()
    }
}

// MARK: - 应用历史记录

@MainActor
final class HistoryController: ObservableObject {
    enum RecordingState: Equatable {
        case recording
        case pausedByUser
        case disabledInSettings
        case samplingPaused
        case windowClosed

        var title: String {
            switch self {
            case .recording: return L("正在记录")
            case .pausedByUser: return L("已暂停记录")
            case .disabledInSettings: return L("已在设置中关闭")
            case .samplingPaused: return L("更新已暂停，未在记录")
            case .windowClosed: return L("后台运行中，未记录资源用量")
            }
        }

        var isRecording: Bool { self == .recording }
    }

    /// 窗口不可见时仍照常记账；只暂停历史视图的汇总和重绘通知。
    var publishes = true {
        didSet { if publishes && !oldValue { revision += 1 } }
    }
    /// 数据变化时递增，界面据此刷新（约每 5 秒一次，避免每次采样都重绘）。
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String?
    @Published var pausedByUser: Bool {
        didSet { UserDefaults.standard.set(pausedByUser, forKey: SettingsKeys.historyPaused); revision += 1 }
    }
    @Published private(set) var state: RecordingState = .recording

    private(set) var database: HistoryDatabase
    private var lastPublish = Date.distantPast
    private var lastSave = Date()
    private var lastCompact = Date.distantPast
    private var recordingWindow = HistoryWindow(start: ProcessInfo.processInfo.systemUptime)
    private var dirty = false
    private let saveQueue = DispatchQueue(label: "Runvitra.history.save", qos: .utility)
    let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Runvitra", isDirectory: true)
        // 旧版本（TaskScope）的历史记录目录：新目录还不存在时整体搬过来。
        let legacy = base.appendingPathComponent("TaskScope", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path), FileManager.default.fileExists(atPath: legacy.path) {
            try? FileManager.default.moveItem(at: legacy, to: dir)
        }
        fileURL = dir.appendingPathComponent("history.json")
        pausedByUser = UserDefaults.standard.bool(forKey: SettingsKeys.historyPaused)
        if let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
           let db = try? HistoryDatabase.load(from: data),
           db.version == HistoryDatabase.currentVersion {
            database = db
        } else {
            database = HistoryDatabase(createdAt: Date())
        }
    }

    func updateState(settings: AppSettings, samplingPaused: Bool, windowVisible: Bool) {
        let next: RecordingState
        if !settings.historyEnabled {
            next = .disabledInSettings
        } else if pausedByUser {
            next = .pausedByUser
        } else if samplingPaused {
            next = .samplingPaused
        } else if !windowVisible && !settings.historyInBackground {
            next = .windowClosed
        } else {
            next = .recording
        }
        if next != state {
            if next == .recording { recordingWindow = HistoryWindow(start: ProcessInfo.processInfo.systemUptime) }
            state = next
        }
    }

    /// - Parameter usageSampled: 这一轮是否采了逐进程数据；没有时只记「最近的应用」，不把这段时间算作已采集。
    func ingest(sections: [ProcessSection], result: SamplingResult, expectedInterval: TimeInterval, retentionDays: Int) {
        let interval = result.interval, date = result.date
        // 「过去 12 小时内的应用」只记应用名称和起止时间：在后台运行（窗口关闭）时也记，
        // 用户暂停或在设置里关闭历史记录时不记。第一轮采样（interval 为 0）也记。
        if state != .pausedByUser && state != .disabledInSettings {
            database.observeApps(result.apps, at: date, interval: max(interval, expectedInterval))
            dirty = true
        }
        guard state == .recording else { return }
        guard result.processesSampled else {
            recordingWindow = HistoryWindow(start: result.sampledAt)
            return
        }
        if interval > max(10, expectedInterval * 3) { recordingWindow = HistoryWindow(start: result.sampledAt) }
        guard let window = recordingWindow.advance(at: result.sampledAt, networkTime: result.networkSampleTime,
                                                   topTime: result.topSampleTime), interval > 0 else { return }
        let deltas = HistoryDeltaBuilder.deltas(from: sections, interval: interval, window: window)
        database.record(deltas, at: date, interval: interval, newSegment: window.newSegment)
        dirty = true
        if date.timeIntervalSince(lastCompact) > 3600 {
            database.compact(now: date, retentionDays: retentionDays)
            lastCompact = date
        }
        if publishes && date.timeIntervalSince(lastPublish) >= 5 {
            lastPublish = date
            revision += 1
        }
        if date.timeIntervalSince(lastSave) >= 120 {
            saveNow()
        }
    }

    private nonisolated static func write(_ snapshot: HistoryDatabase, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic])
    }

    func saveNow() {
        guard dirty else { return }
        dirty = false
        lastSave = Date()
        let snapshot = database
        let url = fileURL
        // 关窗、定期保存和退出必须按顺序落盘，避免旧快照晚于新快照写入。
        saveQueue.async { [weak self] in
            let message: String?
            do {
                try Self.write(snapshot, to: url)
                message = nil
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async { [weak self] in
                if message != nil { self?.dirty = true }
                if self?.lastError != message { self?.lastError = message }
            }
        }
    }

    /// 即使刚关窗已把 dirty 清零，退出前也要等已排队的保存完成。
    func saveSynchronously() {
        let snapshot = dirty ? database : nil
        let url = fileURL
        do {
            try saveQueue.sync {
                if let snapshot { try Self.write(snapshot, to: url) }
            }
            dirty = false
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clear() {
        database.clear(now: Date())
        recordingWindow = HistoryWindow(start: ProcessInfo.processInfo.systemUptime)
        dirty = true
        saveNow()
        revision += 1
    }

    func rows(range: HistoryRange, appsOnly: Bool, now: Date = Date()) -> [HistoryRow] {
        database.summary(range: range, now: now, appsOnly: appsOnly)
    }

    /// 过去 12 小时内见过、现在已经不在运行的应用，以及 Runvitra 在这 12 小时里实际记录了多久。
    func recentQuitApps(running: [AppDescriptor], now: Date = Date()) -> (apps: [RecentAppRecord], usage: [String: HistoryUsage], covered: TimeInterval) {
        let runningKeys = Set(running.filter(\.isRegular).map(\.historyKey))
        let apps = database.recentApps(now: now).filter { !runningKeys.contains($0.key) }
        let window = HistoryDatabase.recentAppsWindow
        return (apps, database.usage(last: window, now: now), database.appsCoveredSeconds(last: window, now: now))
    }
}

// MARK: - 提醒

struct AlertRecord: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let title: String
    let body: String
}

@MainActor
final class AlertController: ObservableObject {
    @Published private(set) var recent: [AlertRecord] = []
    /// 系统通知的授权状态；显示时才翻译，切换界面语言后文字随之更新。
    enum NotificationStatus {
        case notRequested, notAnApp, granted, denied

        var title: String {
            switch self {
            case .notRequested: return L("未请求")
            case .notAnApp: return L("未以 .app 运行，只在应用内显示提醒")
            case .granted: return L("已允许系统通知")
            case .denied: return L("系统通知未获允许，只在应用内显示")
            }
        }
    }

    @Published private(set) var notificationStatus: NotificationStatus = .notRequested

    private var processCPU = SustainedThresholdDetector<String>(threshold: 80, duration: 60, cooldown: 900)
    private var processMemory = SustainedThresholdDetector<String>(threshold: 0, duration: 60, cooldown: 900)
    private var systemCPU = SustainedThresholdDetector<String>(threshold: 90, duration: 60, cooldown: 900)
    private var systemMemory = SustainedThresholdDetector<String>(threshold: 90, duration: 60, cooldown: 900)

    /// 系统通知需要以 .app 运行（有 Bundle ID）。
    var canUseNotifications: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    func configure(_ s: AlertSettings) {
        processCPU.threshold = s.processCPUPercent
        processMemory.threshold = Double(s.processMemoryBytes)
        systemCPU.threshold = s.systemCPUPercent
        systemMemory.threshold = s.systemMemoryPercent
        for d in [\AlertController.processCPU, \AlertController.processMemory, \AlertController.systemCPU, \AlertController.systemMemory] {
            self[keyPath: d].duration = s.sustainSeconds
            self[keyPath: d].cooldown = s.cooldownSeconds
        }
    }

    func requestAuthorization() {
        guard canUseNotifications else {
            notificationStatus = .notAnApp
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor [weak self] in
                self?.notificationStatus = granted ? .granted : .denied
            }
        }
    }

    func evaluate(sections: [ProcessSection], system: SystemMetrics, settings: AppSettings, logicalCores: Int, now: Date) {
        let s = settings.alerts
        guard s.enabled else {
            processCPU.reset(); processMemory.reset(); systemCPU.reset(); systemMemory.reset()
            return
        }
        configure(s)
        var cpuValues: [String: Double] = [:]
        var memoryValues: [String: Double] = [:]
        var names: [String: String] = [:]
        for section in sections {
            for item in section.items {
                names[item.id] = item.displayName
                if let c = item.cpu.total.value {
                    cpuValues[item.id] = settings.cpuMode.convert(corePercent: c, logicalCores: logicalCores)
                }
                if let m = item.memory.total.value { memoryValues[item.id] = Double(m) }
            }
        }
        let unit = settings.cpuMode == .totalCapacity ? L("（占全部核心）") : L("（单核 = 100%）")
        for e in processCPU.update(cpuValues, at: now) {
            notify(title: L("CPU 使用率持续过高"), body: L("「\(names[e.key] ?? e.key)」的 CPU 已连续 \(Int(s.sustainSeconds)) 秒高于 \(Format.percent(s.processCPUPercent, digits: 0))\(unit)，当前 \(Format.percent(e.value))。"))
        }
        for e in processMemory.update(memoryValues, at: now) {
            notify(title: L("内存占用持续过高"), body: L("「\(names[e.key] ?? e.key)」的内存已连续 \(Int(s.sustainSeconds)) 秒高于 \(Format.bytes(s.processMemoryBytes))，当前 \(Format.bytes(e.value))。"))
        }
        if let cpu = system.cpu.value {
            for e in systemCPU.update(["system": cpu.busy * 100], at: now) {
                notify(title: L("整机 CPU 持续过高"), body: L("整机 CPU 已连续 \(Int(s.sustainSeconds)) 秒高于 \(Format.percent(s.systemCPUPercent, digits: 0))，当前 \(Format.percent(e.value))。"))
            }
        }
        if let mem = system.memory.value {
            for e in systemMemory.update(["system": mem.usedFraction * 100], at: now) {
                notify(title: L("整机内存持续过高"), body: L("已用内存已连续 \(Int(s.sustainSeconds)) 秒高于 \(Format.percent(s.systemMemoryPercent, digits: 0))，当前 \(Format.percent(e.value))。"))
            }
        }
    }

    private func notify(title: String, body: String) {
        recent.insert(AlertRecord(date: Date(), title: title, body: body), at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
        guard canUseNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Runvitra：") + title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

// MARK: - 启动项

@MainActor
final class StartupStore: ObservableObject {
    @Published private(set) var items: [StartupItem] = []
    @Published private(set) var thisApp: StartupItem?
    @Published private(set) var loginItems: [StartupItem]?
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshingThisApp = false
    @Published var message: String?

    private var loaded = false
    private var loginRequest = 0

    func loadIfNeeded() {
        guard !loaded else { return }
        refresh()
    }

    func refresh() {
        loaded = true
        isLoading = true
        refreshThisApp()
        Task.detached(priority: .userInitiated) {
            let list = StartupItemsReader.launchdItems()
            await MainActor.run { [weak self] in
                self?.items = list
                self?.isLoading = false
            }
        }
    }

    /// 切换界面语言后重新读取（列表里有读取时生成的文字）。
    func reloadIfLoaded() {
        if loaded { refresh() } else { refreshThisApp() }
    }

    /// 只刷新 Runvitra 自己的登录项状态（设置窗口用，不读取第三方启动项）。
    func refreshThisApp() {
        // SMAppService.status 是同步的系统查询，不阻塞切换设置和启动项页面的第一帧。
        loginRequest &+= 1
        let request = loginRequest
        isRefreshingThisApp = true
        Task { [weak self] in
            let item = await Task.detached(priority: .userInitiated) { StartupItemsReader.thisAppItem() }.value
            guard let self, request == self.loginRequest else { return }
            self.isRefreshingThisApp = false
            if self.thisApp != item { self.thisApp = item }
        }
    }

    func setThisApp(enabled: Bool) {
        loginRequest &+= 1
        do {
            try StartupItemsReader.setThisAppEnabled(enabled)
            message = enabled ? L("已将 Runvitra 加入登录项。") : L("已将 Runvitra 移出登录项。")
        } catch {
            message = L("无法更改登录项：\(error.localizedDescription)")
        }
        thisApp = StartupItemsReader.thisAppItem()
        isRefreshingThisApp = false
        if thisApp?.status == .requiresApproval {
            message = L("需要在「系统设置 › 通用 › 登录项与扩展」中批准。")
        }
    }

    func loadLoginItems() {
        switch StartupItemsReader.loginItemsViaSystemEvents() {
        case .success(let list):
            loginItems = list
            message = list.isEmpty ? L("「登录时打开」列表为空。") : nil
        case .failure(let error):
            message = L("无法读取「登录时打开」列表：\(error.localizedDescription)")
        }
    }

    var allItems: [StartupItem] {
        (thisApp.map { [$0] } ?? []) + (loginItems ?? []) + items
    }
}

// MARK: - 服务

@MainActor
final class ServicesStore: ObservableObject {
    @Published var domain: LaunchdService.Domain = .user {
        didSet { if oldValue != domain { refresh() } }
    }
    @Published private(set) var services: [LaunchdService] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published private(set) var loadedAt: Date?

    private var request = 0
    private var plists: [LaunchdPlistItem]?
    private var loaded = false

    func loadIfNeeded() {
        guard !loaded else { return }
        refresh()
    }

    /// 切换界面语言后重新读取（错误信息等是读取时生成的文字）。
    func reloadIfLoaded() {
        if loaded { refresh() }
    }

    func refresh() {
        loaded = true
        isLoading = true
        error = nil
        let domain = self.domain
        request += 1
        let current = request
        let cached = plists
        Task.detached(priority: .userInitiated) {
            let plists = cached ?? LaunchdReader.plists(includeSystem: true)
            do {
                let started = Date()
                let list = try LaunchdReader.services(domain: domain, plists: plists)
                await MainActor.run { [weak self] in
                    guard let self, self.request == current, self.domain == domain else { return }
                    self.plists = plists
                    self.services = list
                    self.isLoading = false
                    self.loadedAt = started
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    guard let self, self.request == current, self.domain == domain else { return }
                    self.plists = plists
                    self.services = []
                    self.error = message
                    self.isLoading = false
                }
            }
        }
    }
}

// MARK: - 刷新信号

/// 每次采样发一次变化。菜单栏图标和菜单栏面板观察它，而不是观察整个 PerformanceStore。
@MainActor
final class RefreshFeed: ObservableObject {
    @Published private(set) var revision = 0

    func tick() { revision &+= 1 }
}
