import AppKit
import Combine
import Foundation
import SwiftUI
import RunvitraCore

enum Page: String, CaseIterable, Identifiable, Hashable {
    case processes, performance, appHistory, startup, services, users, settings, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processes: return L("进程")
        case .performance: return L("性能")
        case .appHistory: return L("应用历史")
        case .startup: return L("启动项")
        case .services: return L("服务")
        case .users: return L("用户@@页面")
        case .settings: return L("设置")
        case .about: return L("关于")
        }
    }

    var systemImage: String {
        switch self {
        case .processes: return "square.stack.3d.up"
        case .performance: return "waveform.path.ecg"
        case .appHistory: return "clock.arrow.circlepath"
        case .startup: return "power"
        case .services: return "gearshape.2"
        case .users: return "person.2"
        case .settings: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .processes: return Theme.cpu
        case .performance: return Theme.netSend
        case .appHistory: return Theme.history
        case .startup: return Theme.startup
        case .services: return Theme.services
        case .users: return Theme.users
        case .settings: return Theme.accent
        case .about: return Theme.memory
        }
    }

    /// 侧栏分组。
    enum SidebarGroup: String, CaseIterable, Identifiable {
        case monitor, system, app
        var id: String { rawValue }
        var title: String {
            switch self {
            case .monitor: return L("监视")
            case .system: return L("系统")
            case .app: return "Runvitra"
            }
        }
        var pages: [Page] {
            switch self {
            case .monitor: return [.processes, .performance, .appHistory]
            case .system: return [.startup, .services, .users]
            case .app: return [.settings, .about]
            }
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .processes: return "1"
        case .performance: return "2"
        case .appHistory: return "3"
        case .startup: return "4"
        case .services: return "5"
        case .users: return "6"
        case .settings: return ","
        case .about: return "7"
        }
    }

    var searchPrompt: String? {
        switch self {
        case .processes: return L("名称、PID、:端口、用户或路径")
        case .performance: return nil
        case .appHistory: return L("搜索应用")
        case .startup: return L("搜索启动项")
        case .services: return L("搜索服务")
        case .users: return L("搜索用户")
        case .settings, .about: return nil
        }
    }
}

/// 采样频率。
enum UpdateSpeed: String, CaseIterable, Identifiable {
    case high, normal, often, low, normally, paused

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return L("高（每 0.5 秒）")
        case .normal: return L("正常（每 1 秒）")
        case .often: return L("经常（每 2 秒）")
        case .low: return L("低（每 4 秒）")
        case .normally: return L("一般（每 5 秒）")
        case .paused: return L("已暂停")
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .high: return 0.5
        case .normal: return 1
        case .often: return 2
        case .low: return 4
        case .normally: return 5
        case .paused: return nil
        }
    }
}

/// 外观：跟随系统，或固定为浅色 / 深色。
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .light: return L("浅色")
        case .dark: return L("深色")
        }
    }

    /// nil 表示跟随系统。
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// 强调色。
enum AccentChoice: String, CaseIterable, Identifiable {
    case indigo, system, blue, purple, pink, orange, green, teal, graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .indigo: return L("靛蓝")
        case .system: return L("跟随系统")
        case .blue: return L("蓝色")
        case .purple: return L("紫色")
        case .pink: return L("粉色")
        case .orange: return L("橙色")
        case .green: return L("绿色")
        case .teal: return L("青色")
        case .graphite: return L("石墨")
        }
    }

    /// 当前选择（Theme.accent 绘制时读取）。
    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.accent) ?? "") ?? .indigo
    }

    func nsColor(dark: Bool) -> NSColor {
        func rgb(_ l: (Double, Double, Double), _ d: (Double, Double, Double)) -> NSColor {
            let c = dark ? d : l
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
        switch self {
        case .indigo: return rgb((0.33, 0.34, 0.93), (0.50, 0.52, 1.00))
        case .system: return .controlAccentColor
        case .blue: return rgb((0.00, 0.48, 1.00), (0.04, 0.52, 1.00))
        case .purple: return rgb((0.58, 0.32, 0.86), (0.70, 0.45, 0.98))
        case .pink: return rgb((0.91, 0.26, 0.53), (1.00, 0.38, 0.62))
        case .orange: return rgb((0.95, 0.47, 0.10), (1.00, 0.58, 0.20))
        case .green: return rgb((0.16, 0.66, 0.36), (0.25, 0.78, 0.45))
        case .teal: return rgb((0.05, 0.60, 0.65), (0.20, 0.74, 0.78))
        case .graphite: return rgb((0.42, 0.44, 0.48), (0.62, 0.64, 0.68))
        }
    }

    var color: Color { Color(nsColor: NSColor(name: nil) { a in nsColor(dark: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) }) }
}

/// 菜单栏（托盘）图标显示的内容。
enum MenuBarLabelStyle: String, CaseIterable, Identifiable {
    case icon, cpu, cpuAndMemory, cpuGraph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: return L("只显示图标")
        case .cpu: return L("图标和 CPU 百分比")
        case .cpuAndMemory: return L("CPU 和内存百分比")
        case .cpuGraph: return L("CPU 历史小图")
        }
    }
}

/// Dock 图标显示的内容（对应活动监视器「显示 › Dock 图标」）。
enum DockIconMode: String, CaseIterable, Identifiable {
    case appIcon, cpuUsage, cpuHistory, memory, network, disk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appIcon: return L("应用图标")
        case .cpuUsage: return L("显示 CPU 使用率")
        case .cpuHistory: return L("显示 CPU 历史记录")
        case .memory: return L("显示内存使用率")
        case .network: return L("显示网络使用率")
        case .disk: return L("显示磁盘活动")
        }
    }
}

enum SettingsKeys {
    static let updateSpeed = "updateSpeed"
    static let cpuMode = "cpuPercentMode"
    static let heatColoring = "heatColoring"
    static let alwaysOnTop = "alwaysOnTop"
    static let historyEnabled = "historyEnabled"
    static let historyRetentionDays = "historyRetentionDays"
    static let historyInBackground = "historyRecordInBackground"
    static let historyPaused = "historyPaused"
    static let showMenuBarExtra = "showMenuBarExtra"
    static let keepRunningInMenuBar = "keepRunningInMenuBar"
    static let menuBarLabel = "menuBarLabelStyle"
    static let appIcon = "appIconChoice"
    static let dockIconMode = "dockIconMode"
    static let activityFilter = "activityFilter"
    static let processLens = "processLens"
    static let processLayout = "processLayout"
    static let lensColumnsPrefix = "lensColumns.v2."
    static let showSummary = "showLensSummary"
    static let alerts = "alertSettings"
    static let launchHiddenAtLogin = "launchHiddenAtLogin"
    static let appearance = "appearance"
    static let accent = "accentColor"
    static let autoCheckUpdates = "autoCheckUpdates"
    static let language = "interfaceLanguage"
    static let lastUpdateCheck = "lastUpdateCheck"
}

/// 用户设置。所有数据只保存在本机的 UserDefaults 中。
@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published var updateSpeed: UpdateSpeed {
        didSet { defaults.set(updateSpeed.rawValue, forKey: SettingsKeys.updateSpeed) }
    }
    @Published var cpuMode: CPUPercentMode {
        didSet { defaults.set(cpuMode.rawValue, forKey: SettingsKeys.cpuMode) }
    }
    @Published var heatColoring: Bool {
        didSet { defaults.set(heatColoring, forKey: SettingsKeys.heatColoring) }
    }
    @Published var alwaysOnTop: Bool {
        didSet { defaults.set(alwaysOnTop, forKey: SettingsKeys.alwaysOnTop) }
    }
    /// 在 Runvitra 窗口打开时记录应用历史（默认开启，数据只保存在本机）。
    @Published var historyEnabled: Bool {
        didSet { defaults.set(historyEnabled, forKey: SettingsKeys.historyEnabled) }
    }
    @Published var historyRetentionDays: Int {
        didSet { defaults.set(historyRetentionDays, forKey: SettingsKeys.historyRetentionDays) }
    }
    /// 默认延续前台的资源记录。已明确关闭的用户保留原选择。
    @Published var historyInBackground: Bool {
        didSet { defaults.set(historyInBackground, forKey: SettingsKeys.historyInBackground) }
    }
    @Published var alerts: AlertSettings {
        didSet {
            if let data = try? JSONEncoder().encode(alerts) { defaults.set(data, forKey: SettingsKeys.alerts) }
        }
    }
    @Published var menuBarLabel: MenuBarLabelStyle {
        didSet { defaults.set(menuBarLabel.rawValue, forKey: SettingsKeys.menuBarLabel) }
    }
    @Published private(set) var hasCustomIcon: Bool
    @Published private(set) var importingIcon = false

    func importIcon(from url: URL) async throws {
        guard !importingIcon else { return }
        importingIcon = true
        defer { importingIcon = false }
        try await Task.detached(priority: .userInitiated) { try CustomIcon.save(from: url) }.value
        AppIconChoice.invalidateCustomPreview()
        hasCustomIcon = true
        appIcon = .custom
    }

    func removeCustomIcon() throws {
        guard !importingIcon else { return }
        if let url = CustomIcon.fileURL,
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           attributes[.type] as? FileAttributeType == .typeRegular {
            try FileManager.default.removeItem(at: url)
        }
        AppIconChoice.invalidateCustomPreview()
        hasCustomIcon = false
        if appIcon == .custom { appIcon = .wave }
    }

    @Published var appIcon: AppIconChoice {
        didSet { defaults.set(appIcon.rawValue, forKey: SettingsKeys.appIcon) }
    }
    @Published var dockIconMode: DockIconMode {
        didSet { defaults.set(dockIconMode.rawValue, forKey: SettingsKeys.dockIconMode) }
    }
    /// 作为登录项启动时只在菜单栏运行、不打开主窗口。默认关闭。
    @Published var launchHiddenAtLogin: Bool {
        didSet { defaults.set(launchHiddenAtLogin, forKey: SettingsKeys.launchHiddenAtLogin) }
    }
    /// 外观：默认跟随系统。
    @Published var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: SettingsKeys.appearance) }
    }
    @Published var accent: AccentChoice {
        didSet { defaults.set(accent.rawValue, forKey: SettingsKeys.accent) }
    }
    /// 界面语言：默认跟随系统（中文系统显示简体中文，其他显示英文）。
    /// 切换后 Runvitra 自己的界面立即更新；系统提供的菜单项（例如「编辑」「窗口」）在下次启动时随之切换。
    @Published var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: SettingsKeys.language)
            Self.applyLanguage(language, defaults: defaults)
        }
    }

    static func applyLanguage(_ language: AppLanguage, defaults: UserDefaults) {
        Localization.language = language
        if let value = language.appleLanguagesValue {
            defaults.set(value, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }

    /// 启动时自动检查更新（每天最多一次）。默认关闭：检查更新需要访问 GitHub。
    @Published var autoCheckUpdates: Bool {
        didSet { defaults.set(autoCheckUpdates, forKey: SettingsKeys.autoCheckUpdates) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 默认每 2 秒：数据足够及时，耗电只有每 1 秒的一半左右（活动监视器默认每 5 秒）。
        updateSpeed = UpdateSpeed(rawValue: defaults.string(forKey: SettingsKeys.updateSpeed) ?? "") ?? .often
        cpuMode = CPUPercentMode(rawValue: defaults.string(forKey: SettingsKeys.cpuMode) ?? "") ?? .totalCapacity
        heatColoring = defaults.object(forKey: SettingsKeys.heatColoring) as? Bool ?? true
        alwaysOnTop = defaults.bool(forKey: SettingsKeys.alwaysOnTop)
        historyEnabled = defaults.object(forKey: SettingsKeys.historyEnabled) as? Bool ?? true
        let days = defaults.integer(forKey: SettingsKeys.historyRetentionDays)
        historyRetentionDays = days > 0 ? days : 30
        historyInBackground = defaults.object(forKey: SettingsKeys.historyInBackground) as? Bool ?? true
        if let data = defaults.data(forKey: SettingsKeys.alerts), let decoded = try? JSONDecoder().decode(AlertSettings.self, from: data) {
            alerts = decoded
        } else {
            alerts = AlertSettings()
        }
        menuBarLabel = MenuBarLabelStyle(rawValue: defaults.string(forKey: SettingsKeys.menuBarLabel) ?? "") ?? .cpu
        let icon = AppIconChoice(rawValue: defaults.string(forKey: SettingsKeys.appIcon) ?? "") ?? .wave
        let available = CustomIcon.isAvailable
        hasCustomIcon = available
        appIcon = icon == .custom && !available ? .wave : icon
        dockIconMode = DockIconMode(rawValue: defaults.string(forKey: SettingsKeys.dockIconMode) ?? "") ?? .appIcon
        launchHiddenAtLogin = defaults.bool(forKey: SettingsKeys.launchHiddenAtLogin)
        appearance = AppAppearance(rawValue: defaults.string(forKey: SettingsKeys.appearance) ?? "") ?? .system
        accent = AccentChoice(rawValue: defaults.string(forKey: SettingsKeys.accent) ?? "") ?? .indigo
        autoCheckUpdates = defaults.bool(forKey: SettingsKeys.autoCheckUpdates)
        AppLanguage.systemLanguages = {
            UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
                ?? Locale.preferredLanguages
        }
        language = AppLanguage(rawValue: defaults.string(forKey: SettingsKeys.language) ?? "") ?? .system
        Localization.language = language
    }

    /// 菜单栏图标默认显示；关闭主窗口后默认继续在后台（菜单栏）运行，从菜单栏图标退出。
    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        migrateLegacyDefaults(defaults)
        defaults.register(defaults: [
            SettingsKeys.showMenuBarExtra: true,
            SettingsKeys.keepRunningInMenuBar: true,
        ])
    }

    /// 应用曾经叫 TaskScope（Bundle ID com.taskscope.TaskScope）。第一次以 Runvitra 运行时，
    /// 把旧设置复制过来；只复制旧域里的键，不读全局域。
    static func migrateLegacyDefaults(_ defaults: UserDefaults) {
        let marker = "migratedFromTaskScope"
        guard defaults === UserDefaults.standard, !defaults.bool(forKey: marker) else { return }
        defaults.set(true, forKey: marker)
        let legacy = "com.taskscope.TaskScope" as CFString
        guard let keys = CFPreferencesCopyKeyList(legacy, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] else { return }
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = CFPreferencesCopyAppValue(key as CFString, legacy) {
                defaults.set(value, forKey: key)
            }
        }
    }

    var showMenuBarExtra: Bool { defaults.bool(forKey: SettingsKeys.showMenuBarExtra) }
    var keepRunningInMenuBar: Bool { defaults.bool(forKey: SettingsKeys.keepRunningInMenuBar) }

    /// 读取保存的表格列配置（JSON）。
    func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
