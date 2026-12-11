import AppKit
import Combine
import Foundation
import SwiftUI
import RunvitraCore
import RunvitraMac
import UniformTypeIdentifiers

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct TerminationTarget: Identifiable, Equatable {
    var id: ProcessIdentity { identity }
    let identity: ProcessIdentity
    let name: String
    let protection: ProtectionLevel
    let isApp: Bool
}

struct TerminationRequest: Identifiable, Equatable {
    let id = UUID()
    let kind: TerminationKind
    let targets: [TerminationTarget]
    /// 被保护名单拦下、不会执行的目标及原因。
    let blocked: [String]

    var title: String {
        if targets.count == 1 { return L("\(kind.title)「\(targets[0].name)」？") }
        return L("\(kind.title) \(targets.count) 个进程？")
    }

    var message: String {
        var lines: [String] = []
        switch kind {
        case .quit:
            lines.append(L("应用会收到正常的退出请求，可以先保存数据；普通进程会收到 SIGTERM。"))
        case .forceKill:
            lines.append(L("进程会被立即终止（SIGKILL），未保存的数据会丢失。"))
        }
        let names = targets.prefix(6).map { L("· \($0.name)（PID \($0.identity.pid)）") }
        lines.append(contentsOf: names)
        if targets.count > 6 { lines.append(L("· 以及另外 \(targets.count - 6) 个进程")) }
        for t in targets {
            if case .critical(let warning) = t.protection { lines.append("⚠️ " + warning) }
        }
        if !blocked.isEmpty { lines.append(L("以下目标不会被处理：") + blocked.joined(separator: L("；"))) }
        lines.append(L("执行前会再次核对 PID 与启动时间，目标已退出或已变化时不会执行。"))
        return lines.joined(separator: "\n")
    }
}

/// 发送信号前的确认。
struct SignalRequest: Identifiable, Equatable {
    let id = UUID()
    let signal: ProcessSignal
    let targets: [TerminationTarget]
    let blocked: [String]

    var title: String {
        if targets.count == 1 { return L("向「\(targets[0].name)」发送 \(signal.name)？") }
        return L("向 \(targets.count) 个进程发送 \(signal.name)？")
    }

    var message: String {
        var lines = [signal.title + L("：") + signal.effect]
        lines += targets.prefix(6).map { L("· \($0.name)（PID \($0.identity.pid)）") }
        if targets.count > 6 { lines.append(L("· 以及另外 \(targets.count - 6) 个进程")) }
        for t in targets {
            if case .critical(let warning) = t.protection { lines.append("⚠️ " + warning) }
        }
        if !blocked.isEmpty { lines.append(L("以下目标不会被处理：") + blocked.joined(separator: L("；"))) }
        lines.append(L("执行前会再次核对 PID 与启动时间。"))
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var page: Page = .processes
    @Published var searchText = ""
    /// 性能页选中的设备（PerfDevice.id）。
    @Published var performanceDevice: String = PerfDevice.cpu.id
    /// 进程表选中的行（进程行为 proc:pid:启动时间，应用组为 app:pid）。
    @Published var processSelection: Set<String> = []
    @Published var processLens: ProcessLens = ProcessLens(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.processLens) ?? "") ?? .overview {
        didSet { UserDefaults.standard.set(processLens.rawValue, forKey: SettingsKeys.processLens) }
    }
    @Published var processLayout: ProcessLayout = ProcessLayout(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.processLayout) ?? "") ?? .grouped {
        didSet { UserDefaults.standard.set(processLayout.rawValue, forKey: SettingsKeys.processLayout) }
    }
    @Published var processFilter: ProcessViewFilter = {
        let f = ProcessViewFilter(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.activityFilter) ?? "") ?? .all
        return f == .hierarchical || f == .selected ? .all : f
    }() {
        didSet {
            UserDefaults.standard.set(processFilter.rawValue, forKey: SettingsKeys.activityFilter)
            if processFilter == .selected { frozenSelection = Set(selectedRecords.map(\.identity)) }
        }
    }
    /// 选择「所选进程」视图时冻结的选中集合。
    @Published var frozenSelection: Set<ProcessIdentity> = []
    /// 分组排列中展开的应用（默认收起）。
    @Published var expandedGroups: Set<String> = []
    /// 进程树中收起的进程（默认全部展开）。
    @Published var collapsedTree: Set<ProcessIdentity> = []
    @Published var showInspector = false
    @Published var showSummary = UserDefaults.standard.object(forKey: SettingsKeys.showSummary) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSummary, forKey: SettingsKeys.showSummary) }
    }
    @Published var showStopDialog = false
    /// 递增时进程页把当前透镜的列恢复为默认。
    @Published private(set) var columnsResetToken = 0
    @Published var inspectorTab: ProcessInspector.Tab = .overview
    @Published var settingsCategory: SettingsCategory = .general
    /// 由主窗口提供的 openWindow 动作（菜单命令之外打开浮动窗口用，也供 CI 自检使用）。
    var openWindowHandler: ((String) -> Void)?
    /// 菜单栏图标提供的 openWindow 动作：主窗口关闭后用它重新打开窗口。
    var backgroundOpenWindow: ((String) -> Void)?
    @Published var signalRequest: SignalRequest?
    @Published var showRunTask = false
    @Published var showLicense = false
    /// 关于页滚动到的位置（"license"：许可证声明）。
    @Published var aboutScrollTarget: String?
    @Published var terminationRequest: TerminationRequest?
    @Published var toast: ToastMessage?
    @Published private(set) var windowVisible = false
    @Published private(set) var sessions: [LoginSession] = []
    @Published private(set) var consoleUID: UInt32?

    let settings: AppSettings
    let store: ProcessStore
    let performance: PerformanceStore
    let history: HistoryController
    let alerts: AlertController
    let startup = StartupStore()
    let services = ServicesStore()
    let diagnostics = DiagnosticsController()
    let thermal = ThermalStore()
    let updates = UpdateChecker()
    /// 作为登录项启动且设置了「登录时只在菜单栏运行」：不显示主窗口，关闭窗口也不退出。
    private(set) var launchedHiddenAtLogin = false

    private var sampler: SamplingService?
    private var cancellables = Set<AnyCancellable>()
    private weak var mainWindow: NSWindow?
    private var lastSessionRefresh = Date.distantPast
    private var toastTask: Task<Void, Never>?
    private var hasShownWindowOnce = false
    let snapshot: SnapshotDriver?
    let dockTile = DockTileController()

    init() {
        settings = AppSettings()
        performance = PerformanceStore()
        store = ProcessStore(logicalCores: performance.cpuInfo.logicalCores)
        history = HistoryController()
        alerts = AlertController()
        snapshot = SnapshotDriver.fromCommandLine()
        // CI 虚拟机里没有人输入管理员密码：自检时 spindump / 系统诊断改用无密码 sudo。
        if snapshot != nil { PrivilegedRunner.useNonInteractiveSudo = true }

        sampler = SamplingService { [weak self] result in
            self?.handle(result)
        }

        settings.$updateSpeed
            .removeDuplicates()
            .sink { [weak self] speed in self?.apply(speed: speed) }
            .store(in: &cancellables)
        settings.$alwaysOnTop
            .sink { [weak self] onTop in self?.mainWindow?.level = onTop ? .floating : .normal }
            .store(in: &cancellables)
        settings.$appearance
            .removeDuplicates()
            .sink { appearance in NSApp?.appearance = appearance.nsAppearance }
            .store(in: &cancellables)
        settings.$language
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.startup.reloadIfLoaded()
                self?.services.reloadIfLoaded()
                self?.retitleMenus()
            }
            .store(in: &cancellables)
        settings.$alerts
            .map(\.enabled)
            .removeDuplicates()
            .sink { [weak self] enabled in if enabled { self?.alerts.requestAuthorization() } }
            .store(in: &cancellables)

        refreshSessions()
        thermal.start()
        if snapshot == nil { updates.checkAutomaticallyIfDue(settings: settings) }
        snapshot?.start(model: self)
    }

    /// 按设置应用外观（跟随系统 / 浅色 / 深色）。
    func applyAppearance() {
        NSApp.appearance = settings.appearance.nsAppearance
    }

    /// 打开主窗口里的设置页（⌘,、菜单栏面板的齿轮）。
    func openSettingsPage(_ category: SettingsCategory? = nil) {
        if let category { settingsCategory = category }
        page = .settings
        showMainWindow()
    }

    // MARK: 采样

    private func apply(speed: UpdateSpeed) {
        if let interval = speed.interval {
            // 后台运行（主窗口关闭）时至少每 2 秒采样一次，省电。
            sampler?.start(interval: windowVisible ? interval : max(interval, 2))
        } else {
            sampler?.stop()
        }
        updateHistoryState(samplingPaused: speed == .paused)
    }

    func refreshNow() {
        sampler?.sampleOnce()
    }

    private func handle(_ result: SamplingResult) {
        store.update(result)
        performance.append(result.system, interval: result.interval, processCount: result.processes.count)
        performance.appendProcessTotals(result.processes)
        dockTile.update(model: self)
        updateHistoryState(samplingPaused: settings.updateSpeed == .paused)
        history.ingest(
            sections: store.sections,
            apps: result.apps,
            interval: result.interval,
            date: result.date,
            expectedInterval: settings.updateSpeed.interval ?? 1,
            retentionDays: settings.historyRetentionDays
        )
        alerts.evaluate(sections: store.sections, system: result.system, settings: settings, logicalCores: store.logicalCores, now: result.date)
        if result.date.timeIntervalSince(lastSessionRefresh) > 10 { refreshSessions() }
    }

    private func updateHistoryState(samplingPaused: Bool) {
        history.updateState(settings: settings, samplingPaused: samplingPaused, windowVisible: windowVisible)
    }

    func refreshSessions() {
        lastSessionRefresh = Date()
        sessions = UserSessions.sessions()
        consoleUID = UserSessions.consoleUID()
    }

    // MARK: 窗口

    func attach(window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        window.level = settings.alwaysOnTop ? .floating : .normal
    }

    /// 应用启动时调用：判断是否作为登录项启动（系统在打开应用的 Apple 事件里注明）。
    func applicationDidLaunch(asLoginItem: Bool) {
        guard asLoginItem, snapshot == nil, settings.launchHiddenAtLogin,
              UserDefaults.standard.bool(forKey: SettingsKeys.showMenuBarExtra) else { return }
        launchedHiddenAtLogin = true
        mainWindow?.close()
    }

    func windowDidAppear() {
        if launchedHiddenAtLogin && !hasShownWindowOnce {
            hasShownWindowOnce = true
            mainWindow?.close()
            return
        }
        hasShownWindowOnce = true
        windowVisible = true
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        apply(speed: settings.updateSpeed)
    }

    func windowDidDisappear() {
        windowVisible = false
        mainWindow = nil
        apply(speed: settings.updateSpeed)
        history.saveNow()
        // 后台运行：去掉程序坞图标，只留菜单栏图标，并归还窗口占用的内存。
        if keepsRunningInBackground {
            NSApp.setActivationPolicy(.accessory)
            IconCache.shared.removeAll()
            Task { @MainActor in
                // 等 SwiftUI 释放窗口的视图层级后，再把空闲的 malloc 页还给系统。
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    /// 关闭主窗口后继续在后台运行（需要菜单栏图标，才能重新打开或退出）。
    var keepsRunningInBackground: Bool {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: SettingsKeys.showMenuBarExtra) else { return false }
        return defaults.bool(forKey: SettingsKeys.keepRunningInMenuBar) || launchedHiddenAtLogin
    }

    /// 打开（或前置）主窗口。
    func showMainWindow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
        } else if let open = openWindowHandler ?? backgroundOpenWindow {
            open("main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    var window: NSWindow? { mainWindow }

    // MARK: 提示

    func show(_ text: String, isError: Bool = false) {
        let message = ToastMessage(text: text, isError: isError)
        toast = message
        if let window = mainWindow {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if self?.toast?.id == message.id { self?.toast = nil }
        }
    }

    // MARK: 选中项

    /// 进程页选中的进程记录（应用组取主进程）。
    var selectedRecords: [ProcessRecord] {
        page == .processes ? records(forRowIDs: processSelection) : []
    }

    /// 检查器显示的进程：只选中一行时的那个进程（应用组取主进程）。
    var inspectedIdentity: ProcessIdentity? {
        guard processSelection.count == 1 else { return nil }
        return records(forRowIDs: processSelection).first?.identity
    }

    /// 表格行 ID → 进程记录（应用组取主进程；分段标题忽略）。
    func records(forRowIDs ids: Set<String>) -> [ProcessRecord] {
        ids.sorted().compactMap { id -> ProcessRecord? in
            if id.hasPrefix("app:"), let pid = Int32(id.dropFirst(4)) {
                return store.group(appPID: pid)?.main ?? store.recordsByPID[pid]
            }
            if let identity = Self.identity(fromRowID: id) { return store.recordsByIdentity[identity] }
            return nil
        }
    }

    var canTerminateSelection: Bool {
        page == .processes && !selectedRecords.isEmpty
    }

    nonisolated static func rowID(for identity: ProcessIdentity) -> String {
        "proc:\(identity.pid):\(identity.startMicroseconds)"
    }

    nonisolated static func identity(fromRowID id: String) -> ProcessIdentity? {
        let parts = id.split(separator: ":")
        guard parts.count == 3, parts[0] == "proc", let pid = Int32(parts[1]), let start = UInt64(parts[2]) else { return nil }
        return ProcessIdentity(pid: pid, startMicroseconds: start)
    }

    // MARK: 结束进程

    /// 收集要结束的目标。应用组：正常退出只请求应用主进程；强制结束包含全部成员。
    /// - Parameter confirmed: 用户已经在活动监视器风格的「退出 / 强制退出」对话框中确认过。
    func requestTermination(kind: TerminationKind, rowIDs: Set<String>? = nil, confirmed: Bool = false) {
        var targets: [TerminationTarget] = []
        var seen = Set<ProcessIdentity>()
        var blocked: [String] = []
        let own = ProcessControl.ownPID

        func add(_ r: ProcessRecord, name: String? = nil) {
            guard !seen.contains(r.identity) else { return }
            seen.insert(r.identity)
            let display = name ?? r.name
            let protection = TerminationGuard.protection(pid: r.pid, name: r.name, ownPID: own)
            if case .blocked(let reason) = protection {
                blocked.append(L("\(display)：\(reason)"))
                return
            }
            targets.append(TerminationTarget(identity: r.identity, name: display, protection: protection, isApp: store.appPIDs.contains(r.pid)))
        }

        let ids = rowIDs ?? processSelection

        for id in ids {
            if id.hasPrefix("app:"), let pid = Int32(id.dropFirst(4)), let group = store.group(appPID: pid) {
                if let main = group.main { add(main, name: group.app.name) }
                if kind == .forceKill { group.helpers.forEach { add($0) } }
            } else if let identity = Self.identity(fromRowID: id), let r = store.recordsByIdentity[identity] {
                add(r)
            }
        }

        guard !targets.isEmpty else {
            if !blocked.isEmpty { show(blocked.joined(separator: "\n"), isError: true) }
            return
        }
        // 正常退出普通应用（不在保护名单）不需要确认，与 Windows「结束任务」一致。
        let alreadyConfirmed = confirmed && blocked.isEmpty && targets.allSatisfy { $0.protection == .normal }
        if alreadyConfirmed || (kind == .quit && blocked.isEmpty && targets.allSatisfy({ $0.isApp && $0.protection == .normal })) {
            perform(TerminationRequest(kind: kind, targets: targets, blocked: []))
        } else {
            terminationRequest = TerminationRequest(kind: kind, targets: targets, blocked: blocked)
        }
    }

    func perform(_ request: TerminationRequest) {
        terminationRequest = nil
        var messages: [String] = []
        var failures = 0
        for t in request.targets {
            let outcome = ProcessControl.terminate(t.identity, name: t.name, kind: request.kind)
            if !outcome.isSuccess { failures += 1 }
            messages.append(outcome.message)
        }
        if messages.count == 1 {
            show(messages[0], isError: failures > 0)
        } else {
            let summary = failures == 0
                ? L("已处理 \(messages.count) 个进程。")
                : L("已处理 \(messages.count) 个进程，其中 \(failures) 个失败：") + messages.prefix(3).joined(separator: " ")
            show(summary, isError: failures > 0)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.refreshNow()
        }
    }

    // MARK: 发送信号

    func requestSignal(_ signal: ProcessSignal, identities: Set<ProcessIdentity>? = nil) {
        let ids = identities ?? Set(selectedRecords.map(\.identity))
        var targets: [TerminationTarget] = []
        var blocked: [String] = []
        let own = ProcessControl.ownPID
        for id in ids.sorted(by: { $0.pid < $1.pid }) {
            guard let r = store.recordsByIdentity[id] else { continue }
            let protection = TerminationGuard.protection(pid: r.pid, name: r.name, ownPID: signal == .resume ? -1 : own)
            if case .blocked(let reason) = protection {
                blocked.append(L("\(r.name)：\(reason)"))
                continue
            }
            targets.append(TerminationTarget(identity: r.identity, name: r.name, protection: protection, isApp: store.appPIDs.contains(r.pid)))
        }
        guard !targets.isEmpty else {
            show(blocked.isEmpty ? L("没有选中进程。") : blocked.joined(separator: "\n"), isError: true)
            return
        }
        let request = SignalRequest(signal: signal, targets: targets, blocked: blocked)
        if signal.isDestructive {
            signalRequest = request
        } else {
            perform(request)
        }
    }

    func perform(_ request: SignalRequest) {
        signalRequest = nil
        var failures = 0
        var messages: [String] = []
        for t in request.targets {
            let outcome = ProcessControl.send(request.signal, to: t.identity, name: t.name)
            if !outcome.isSuccess { failures += 1 }
            messages.append(outcome.message)
        }
        show(messages.count == 1 ? messages[0] : L("已向 \(messages.count) 个进程发送 \(request.signal.name)") + (failures > 0 ? L("，\(failures) 个失败。") : L("。")), isError: failures > 0)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            self?.refreshNow()
        }
    }

    /// 在检查器中查看进程。
    func inspect(_ identity: ProcessIdentity) {
        page = .processes
        var row = Self.rowID(for: identity)
        if processLayout == .grouped {
            // 分组排列：应用主进程选中应用组那一行；辅助进程展开所在的应用组。
            for case .group(let g) in store.sections.flatMap(\.items) where g.members.contains(where: { $0.identity == identity }) {
                if g.main?.identity == identity { row = g.id } else { expandedGroups.insert(g.id) }
                break
            }
        }
        processSelection = [row]
        showInspector = true
    }

    // MARK: 页眉

    var pageSubtitle: String? {
        switch page {
        case .processes: return "\(processFilter.title) · \(processLayout.title)"
        case .performance: return performance.cpuInfo.brand
        case .appHistory: return L("仅含 Runvitra 运行期间采集的数据")
        case .repository: return L("源代码、发布版本与问题反馈")
        case .about: return L("版本 \(UpdateChecker.currentVersion)")
        default: return nil
        }
    }

    func resetLensColumns() {
        UserDefaults.standard.removeObject(forKey: SettingsKeys.lensColumnsPrefix + processLens.rawValue)
        columnsResetToken += 1
    }

    // MARK: 其他操作

    func revealInFinder(_ records: [ProcessRecord]) {
        let urls = records.compactMap { r -> URL? in
            guard let path = r.executablePath else { return nil }
            return URL(fileURLWithPath: BundlePath.outermostAppBundle(of: path) ?? path)
        }
        if urls.isEmpty {
            show(L("无法取得所选进程的可执行文件路径（可能属于其他用户）。"), isError: true)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func showDetails(for record: ProcessRecord) {
        inspect(record.identity)
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// 导出当前完整快照（不受搜索影响）。
    func exportCSV() {
        guard store.result != nil else {
            show(L("还没有采样数据。"), isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "Runvitra-\(formatter.string(from: Date())).csv"
        panel.message = L("导出全部 \(store.processCount) 个进程的当前快照（不受搜索影响）。数值列为原始数字；读不到的值写为 pending / denied / unsupported / unavailable。")
        panel.canCreateDirectories = true
        let csv = ProcessCSVExporter.export(sections: store.sections, cpuMode: settings.cpuMode, logicalCores: store.logicalCores)
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                self?.show(L("已导出到 \(url.lastPathComponent)。"))
            } catch {
                self?.show(L("导出失败：\(error.localizedDescription)"), isError: true)
            }
        }
        if let window = mainWindow {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    /// SwiftUI 不会因为语言变化重建菜单栏：把 Runvitra 自己的菜单项换成新语言。
    /// 系统提供的菜单项（隐藏其他、服务、编辑菜单等）在重新打开后切换。
    func retitleMenus() {
        let target = Localization.language
        func walk(_ menu: NSMenu?) {
            guard let menu else { return }
            if let t = Localization.retitle(menu.title, to: target) { menu.title = t }
            for item in menu.items {
                if let t = Localization.retitle(item.title, to: target) { item.title = t }
                walk(item.submenu)
            }
        }
        walk(NSApp.mainMenu)
    }

    /// 重新打开 Runvitra（切换语言后让系统菜单项也随之切换）：等本进程退出（历史记录保存完）再打开。
    func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                          "sh", String(getpid()), Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    func willTerminate() {
        history.saveSynchronously()
    }
}
