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
        if kind == .forceKill { lines.append(L("未保存的数据会丢失。")) }
        let names = targets.prefix(6).map { L("· \($0.name)（PID \($0.identity.pid)）") }
        lines.append(contentsOf: names)
        if targets.count > 6 { lines.append(L("· 以及另外 \(targets.count - 6) 个进程")) }
        for t in targets {
            if case .critical(let warning) = t.protection { lines.append("⚠️ " + warning) }
        }
        if !blocked.isEmpty { lines.append(L("以下目标不会被处理：") + blocked.joined(separator: L("；"))) }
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
    /// 进程表选中的行：proc / app / helper，均带 PID 和启动时间。
    @Published var processSelection: Set<String> = []
    /// 只引用进程页现有的行缓存，页面销毁时不保留快照。
    weak var processRows: ProcessesView.RowCache?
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
    /// 打开对话框时冻结整行（包括当时可见的辅助进程），不能在确认时重新读取选择。
    @Published private(set) var stopSelection: [ProcessItem]?
    var showStopDialog: Bool {
        get { stopSelection != nil }
        set {
            if !newValue { stopSelection = nil }
            else if stopSelection == nil {
                let items = selectedItems.filter { $0.controlTarget != nil }
                if !items.isEmpty { stopSelection = items }
            }
        }
    }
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
    @Published var terminationRequest: TerminationRequest?
    @Published var toast: ToastMessage?
    @Published private(set) var windowVisible = false
    /// 菜单栏面板正在显示（它列出 CPU 占用最高的进程，后台也要采逐进程数据）。
    @Published var menuPanelVisible = false
    /// 面板显示时每次采样发一次变化，面板据此刷新。
    let menuPanelFeed = RefreshFeed()
    /// 百分比只在最终显示的内容变化时刷新，趋势图仍逐次刷新。
    let trayFeed = RefreshFeed()
    private var lastTrayText: (cpu: String, memory: String)?
    /// 主窗口确实在屏幕上（没有最小化、隐藏或被其他窗口完全挡住）。
    @Published private(set) var mainWindowOnScreen = true
    private var occlusionObserver: NSObjectProtocol?
    /// 最近一次的主窗口（关闭后 mainWindow 为 nil，但它可能还在 NSApp.windows 里）。
    private weak var lastMainWindow: NSWindow?

    /// 仅决定是否发布主窗口的界面更新，不决定监控速度。
    var uiActive: Bool { windowVisible && mainWindowOnScreen }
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

        // 有些 macOS 版本会保留关闭窗口的 SwiftUI 视图，onDisappear 未必及时触发。
        // 等 AppKit 完成关窗，若已由视图处理、换了窗口或立即重开，就不再重复处理。
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self, let window = notification.object as? NSWindow, window === self.lastMainWindow else { return }
                if notification.name == NSWindow.willCloseNotification {
                    if self.mainWindow === window && !window.isVisible { self.windowDidDisappear() }
                } else if !self.windowVisible && self.hasShownWindowOnce && window.isVisible {
                    // 重用同一棵视图时，SwiftUI 也可能不会再次调用 onAppear。
                    self.attach(window: window)
                    self.windowDidAppear()
                }
            }
            .store(in: &cancellables)

        settings.$updateSpeed
            .removeDuplicates()
            .sink { [weak self] speed in self?.updateSamplingProfile(speed: speed) }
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
        Publishers.Merge(settings.$dockIconMode.dropFirst().removeDuplicates().map { _ in () },
                         settings.$appIcon.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.dockTile.update(model: self, refreshIcon: true)
            }
            .store(in: &cancellables)
        // @Published 在赋值前发出，推迟到下一轮读新值。
        Publishers.MergeMany(
            $page.map { _ in () }.eraseToAnyPublisher(),
            $processLens.map { _ in () }.eraseToAnyPublisher(),
            $windowVisible.map { _ in () }.eraseToAnyPublisher(),
            $menuPanelVisible.map { _ in () }.eraseToAnyPublisher(),
            settings.$historyEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$historyInBackground.map { _ in () }.eraseToAnyPublisher(),
            history.$pausedByUser.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.updateSamplingProfile() }
        .store(in: &cancellables)

        refreshSessions()
        thermal.onSample = { [weak self] in
            if let self, self.menuPanelVisible { self.menuPanelFeed.tick() }
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in self?.thermal.suspendCurve() }
            .store(in: &cancellables)
        thermal.start(interval: 10)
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

    private var appliedInterval: TimeInterval?
    /// 历史开关只决定是否记账。所有页面、菜单栏常驻、遮挡和最小化都保留完整数据源。
    /// 持续使用所选透镜的加速间隔，不因切页或关窗重启工具、丢失差值基准。
    func samplingProfile() -> SamplingProfile {
        let lens = processLens
        return SamplingProfile(
            processes: true,
            networkInterval: lens == .network ? 2 : 6,
            topInterval: lens == .energy ? 1 : (lens == .memory ? 3 : (menuPanelVisible ? 4 : 6)),
            topPower: lens == .energy,
            detailInterval: lens == .gpu || lens == .energy ? 2 : 5,
            portInterval: lens == .network ? 4 : 15,
            taskInfo: true
        )
    }

    private var appliedProfile: SamplingProfile?
    private weak var observedMenuPanel: NSWindow?
    private var menuPanelObserver: NSObjectProtocol?

    /// 面板打开时立即显示最近一轮完整快照；只有快照过期时才补采。
    func observeMenuPanel(_ window: NSWindow) {
        guard observedMenuPanel !== window else { return }
        if let menuPanelObserver { NotificationCenter.default.removeObserver(menuPanelObserver) }
        observedMenuPanel = window
        menuPanelObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            let visible = window.occlusionState.contains(.visible) && window.isVisible
            MainActor.assumeIsolated { self?.setMenuPanelVisible(visible) }
        }
        setMenuPanelVisible(window.isVisible)
    }

    private func setMenuPanelVisible(_ visible: Bool) {
        guard visible != menuPanelVisible else { return }
        menuPanelVisible = visible
        guard visible else { return }
        menuPanelFeed.tick()
        guard let interval = settings.updateSpeed.interval,
              store.result.map({ Date().timeIntervalSince($0.date) >= interval }) ?? true else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.menuPanelVisible, self.settings.updateSpeed != .paused,
                  self.store.result.map({ Date().timeIntervalSince($0.date) >= interval }) ?? true else { return }
            self.refreshNow()
        }
    }

    /// 连续监控时保留温度和风扇曲线；菜单栏展开时至少按原来的 3 秒间隔读取。
    private var thermalInterval: TimeInterval? {
        if page == .performance { return 2 }
        return menuPanelVisible ? 3 : 10
    }

    private func updateSamplingProfile(speed: UpdateSpeed? = nil) {
        // @Published 在赋值前发出，速度变更时直接使用事件中的新值。
        let speed = speed ?? settings.updateSpeed
        updateHistoryState(samplingPaused: speed == .paused)
        thermal.setInterval(thermalInterval)
        let profile = samplingProfile()
        if profile != appliedProfile {
            appliedProfile = profile
            sampler?.setProfile(profile)
        }
        // 用户选择的更新速度在后台也保持不变；不可见时只抑制界面发布，不降级采集频率。
        let interval = speed.interval
        guard interval != appliedInterval else { return }
        appliedInterval = interval
        if let interval { sampler?.start(interval: interval) } else { sampler?.stop() }
    }

    func refreshNow() {
        sampler?.sampleOnce()
    }

    func clearCPUHistory() {
        performance.clearCPUHistory()
        if settings.menuBarLabel == .cpuGraph { trayFeed.tick() }
        if menuPanelVisible { menuPanelFeed.tick() }
        dockTile.update(model: self)
    }

    /// 主线程处理采样结果累计用掉的秒数（自检用来区分数据处理和界面重绘的开销）。
    private(set) var processingSeconds: Double = 0

    private func handle(_ result: SamplingResult) {
        let started = ProcessInfo.processInfo.systemUptime
        defer { processingSeconds += ProcessInfo.processInfo.systemUptime - started }
        updatePublishing()
        if result.processesSampled {
            store.update(result)
        }
        performance.append(result.system, sampledAt: result.sampledAt, processCount: store.processCount)
        performance.appendProcessTotals(result.processesSampled ? result.processes : nil)
        dockTile.update(model: self)
        updateHistoryState(samplingPaused: settings.updateSpeed == .paused)
        history.ingest(
            sections: result.processesSampled ? store.sections : [], result: result,
            expectedInterval: settings.updateSpeed.interval ?? 1,
            retentionDays: settings.historyRetentionDays
        )
        alerts.evaluate(sections: store.sections, system: result.system, settings: settings, logicalCores: store.logicalCores, now: result.date)
        if result.date.timeIntervalSince(lastSessionRefresh) > 10 { refreshSessions() }
        if menuPanelVisible { menuPanelFeed.tick() }
        updateTray(result.system)
    }

    private func updateTray(_ system: SystemMetrics) {
        switch settings.menuBarLabel {
        case .icon:
            lastTrayText = nil
            return
        case .cpuGraph:
            lastTrayText = nil
        case .cpu, .cpuAndMemory:
            let cpu = system.cpu.value.map { Format.percent($0.busy * 100, digits: 0) } ?? "—"
            let memory = settings.menuBarLabel == .cpuAndMemory
                ? system.memory.value.map { Format.percent($0.usedFraction * 100, digits: 0) } ?? "—" : ""
            if let lastTrayText, lastTrayText == (cpu, memory) { return }
            lastTrayText = (cpu, memory)
        }
        trayFeed.tick()
    }

    private func updateHistoryState(samplingPaused: Bool) {
        history.updateState(settings: settings, samplingPaused: samplingPaused, windowVisible: windowVisible)
    }

    func refreshSessions() {
        lastSessionRefresh = Date()
        // 没变就不赋值：AppModel 的每次发布都会让整个窗口重新求值。
        let next = UserSessions.sessions()
        if next != sessions { sessions = next }
        let uid = UserSessions.consoleUID()
        if uid != consoleUID { consoleUID = uid }
    }

    // MARK: 窗口

    /// ⌘F：聚焦工具栏里的搜索框。
    func focusSearch() {
        guard let window = mainWindow else { return }
        if let item = window.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first {
            item.beginSearchInteraction()
        } else if let field = window.toolbarSearchField {
            window.makeFirstResponder(field)
        }
    }

    func attach(window: NSWindow) {
        guard mainWindow !== window, windowVisible || window !== lastMainWindow || window.isVisible else { return }
        mainWindow = window
        lastMainWindow = window
        window.level = settings.alwaysOnTop ? .floating : .normal
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        mainWindowOnScreen = true
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            let onScreen = window.occlusionState.contains(.visible)
            MainActor.assumeIsolated { self?.setMainWindowOnScreen(onScreen) }
        }
    }

    /// 只有主窗口（或浮动窗口）在屏幕上时，进程和性能数据的变化才通知界面。
    private func updatePublishing() {
        performance.publishes = uiActive || auxiliaryWindowVisible
        store.publishes = uiActive
        history.publishes = uiActive
        thermal.publishes = uiActive
    }

    /// 主窗口以外的普通窗口（CPU 使用率等浮动窗口）在屏幕上。
    private var auxiliaryWindowVisible: Bool {
        NSApp.windows.contains {
            $0.isVisible && $0 !== mainWindow && $0 !== lastMainWindow
                && !($0 is NSPanel) && !$0.className.contains("StatusBar")
        }
    }

    private func setMainWindowOnScreen(_ onScreen: Bool) {
        guard onScreen != mainWindowOnScreen else { return }
        mainWindowOnScreen = onScreen
        updatePublishing()
        updateSamplingProfile()
        // 回到窗口时立即刷新，不显示被挡住期间的旧数据。
        if onScreen && settings.updateSpeed != .paused { refreshNow() }
    }

    /// 应用启动时调用：判断是否作为登录项启动（系统在打开应用的 Apple 事件里注明）。
    func applicationDidLaunch(asLoginItem: Bool) {
        dockTile.update(model: self)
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
        guard !windowVisible else { return }
        hasShownWindowOnce = true
        windowVisible = true
        updatePublishing()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        updateSamplingProfile()
    }

    func windowDidDisappear() {
        guard windowVisible || mainWindow != nil else { return }
        windowVisible = false
        mainWindow = nil
        updatePublishing()
        updateSamplingProfile()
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

    /// 搜索、切换排列、折叠后不可见的行不能参与命令，即使 AppKit 还没同步选择。
    private var selectedItems: [ProcessItem] {
        guard page == .processes, !processSelection.isEmpty, let processRows else { return [] }
        return processRows.items(for: processSelection).filter { item in
            guard let primary = item.primary else { return false }
            return store.recordIndex[primary.identity] != nil
        }
    }

    var selectedRecords: [ProcessRecord] {
        selectedItems.compactMap { $0.primary }.compactMap { store.recordIndex[$0.identity] }
    }

    var inspectedIdentity: ProcessIdentity? {
        guard processSelection.count == 1 else { return nil }
        return selectedItems.first?.primary?.identity
    }

    var canTerminateSelection: Bool {
        selectedItems.contains { $0.controlTarget != nil }
    }

    nonisolated static func rowID(for identity: ProcessIdentity) -> String {
        "proc:\(identity.pid):\(identity.startMicroseconds)"
    }

    nonisolated static func identity(fromRowID id: String) -> ProcessIdentity? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "proc", let pid = Int32(parts[1]), let start = UInt64(parts[2]) else { return nil }
        return ProcessIdentity(pid: pid, startMicroseconds: start)
    }

    // MARK: 结束进程

    func requestTermination(kind: TerminationKind, rowIDs: Set<String>? = nil, confirmed: Bool = false) {
        guard let rowIDs else {
            requestTermination(kind: kind, items: selectedItems, confirmed: confirmed)
            return
        }
        // 检查器和自检显式指定的单进程不依赖当前页面、选中项或应用组是否展开。
        let singles = rowIDs.compactMap { id -> ProcessItem? in
            guard let identity = Self.identity(fromRowID: id), let record = store.recordIndex[identity] else { return nil }
            return .single(record)
        }
        let groups = rowIDs.filter { $0.hasPrefix("app:") || $0.hasPrefix("helper:") }
        let items = groups.isEmpty ? [] : processRows?.items(for: groups) ?? []
        requestTermination(kind: kind, items: items + singles, confirmed: confirmed)
    }

    /// 组操作只包含发起时可见的主进程和包内辅助进程；归属统计的系统服务不随组退出。
    func requestTermination(kind: TerminationKind, items: [ProcessItem], confirmed: Bool = false) {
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

        for item in items {
            for record in item.terminationRecords(for: kind, in: store.recordIndex) {
                if case .group(let group) = item, group.main?.identity == record.identity {
                    add(record, name: group.app.name)
                } else {
                    add(record)
                }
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
        let ids = identities ?? Set(selectedItems.compactMap { $0.controlTarget?.identity })
        var targets: [TerminationTarget] = []
        var blocked: [String] = []
        let own = ProcessControl.ownPID
        for id in ids.sorted(by: { $0.pid < $1.pid }) {
            guard let r = store.recordIndex[id] else { continue }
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

    /// 表格上的检查保留原行，不能把展开的主进程子行提升成「整组」。
    func inspect(_ item: ProcessItem) {
        guard page == .processes, let primary = item.primary, store.recordIndex[primary.identity] != nil,
              processRows?.items(for: [item.id]).first != nil else { return }
        processSelection = [item.id]
        showInspector = true
    }

    /// 服务列表和进程列表独立刷新。PID 已复用则拒绝跳转；新进程尚未进入快照时只补一轮。
    func inspectService(pid: Int32, listedAt: Date?) {
        guard case .found(let target) = ProcessSampler.lookupIdentity(pid: pid) else {
            show(L("PID \(pid) 已退出"), isError: true)
            return
        }
        guard listedAt.map({ target.startDate <= $0 }) ?? true else {
            show(TerminationCheck.identityChanged.message, isError: true)
            return
        }
        if store.recordIndex[target] != nil { inspect(target); return }
        sampler?.sampleOnce { [weak self] in
            guard let self, self.page == .services else { return }
            guard self.store.recordIndex[target] != nil, ProcessSampler.lookupIdentity(pid: pid) == .found(target) else {
                self.show(L("PID \(pid) 已退出"), isError: true)
                return
            }
            self.inspect(target)
        }
    }

    /// 从检查器的父进程链接或其他页面跳转。
    func inspect(_ identity: ProcessIdentity) {
        guard let record = store.recordIndex[identity] else { return }
        if !searchText.isEmpty && (page != .processes || !ProcessSearch(searchText).matches(record)) { searchText = "" }
        if processFilter != .all {
            let apps = Set((store.result?.apps ?? []).filter(\.isRegular).map(\.pid))
            if !processFilter.includes(record, currentUID: getuid(), selected: frozenSelection, appPIDs: apps) {
                processFilter = .all
            }
        }
        page = .processes
        var row = Self.rowID(for: identity)
        if processLayout == .grouped {
            for section in store.sections {
                guard let group = section.items.first(where: { item in
                    guard case .group(let g) = item else { return false }
                    return g.main?.identity == identity || g.helpers.contains { $0.identity == identity }
                }), case .group(let g) = group else { continue }
                if g.main?.identity == identity { row = g.id } else { expandedGroups.insert(g.expansionID) }
                break
            }
        } else if processLayout == .tree, !collapsedTree.isEmpty {
            var child = record
            var seen = Set<Int32>()
            while let parent = store.recordIndex.parent(of: child), seen.insert(parent.pid).inserted {
                collapsedTree.remove(parent.identity)
                child = parent
            }
        }
        processSelection = [row]
        showInspector = true
    }

    // MARK: 页眉

    var pageSubtitle: String? {
        switch page {
        case .appHistory: return L("Runvitra 运行期间的记录")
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
        guard let sampler, store.result != nil else {
            show(L("还没有采样数据。"), isError: true)
            return
        }
        let mode = settings.cpuMode
        // 主动暂停时导出用户看到的冻结快照，不擅自恢复计时器。
        if settings.updateSpeed == .paused {
            presentCSV(store.sections, mode: mode)
            return
        }
        guard !preparingCSV else { return }
        preparingCSV = true
        sampler.exportSnapshot { [weak self] sections in
            guard let self else { return }
            self.preparingCSV = false
            guard !sections.isEmpty else { self.show(L("还没有采样数据。"), isError: true); return }
            self.presentCSV(sections, mode: mode)
        }
    }

    private var preparingCSV = false

    private func presentCSV(_ sections: [ProcessSection], mode: CPUPercentMode) {
        let count = sections.reduce(0) { $0 + $1.processCount }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "Runvitra-\(formatter.string(from: Date())).csv"
        panel.message = L("导出全部 \(count) 个进程")
        panel.canCreateDirectories = true
        let cores = store.logicalCores
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                do {
                    try await Task.detached(priority: .userInitiated) {
                        let csv = ProcessCSVExporter.export(sections: sections, cpuMode: mode, logicalCores: cores)
                        try csv.write(to: url, atomically: true, encoding: .utf8)
                    }.value
                    self?.show(L("已导出到 \(url.lastPathComponent)。"))
                } catch {
                    self?.show(L("导出失败：\(error.localizedDescription)"), isError: true)
                }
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
        thermal.suspendCurve()
        history.saveSynchronously()
    }
}
