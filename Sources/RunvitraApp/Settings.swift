import Combine
import Foundation
import SwiftUI
import RunvitraCore

enum Page: String, CaseIterable, Identifiable, Hashable {
    case processes, performance, appHistory, startup, services, users

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processes: return "进程"
        case .performance: return "性能"
        case .appHistory: return "应用历史"
        case .startup: return "启动项"
        case .services: return "服务"
        case .users: return "用户"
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
        }
    }

    /// 侧栏分组。
    enum SidebarGroup: String, CaseIterable, Identifiable {
        case monitor, system
        var id: String { rawValue }
        var title: String {
            switch self {
            case .monitor: return "监视"
            case .system: return "系统"
            }
        }
        var pages: [Page] {
            switch self {
            case .monitor: return [.processes, .performance, .appHistory]
            case .system: return [.startup, .services, .users]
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
        }
    }

    var searchPrompt: String? {
        switch self {
        case .processes: return "名称、PID、:端口、用户或路径"
        case .performance: return nil
        case .appHistory: return "搜索应用"
        case .startup: return "搜索启动项"
        case .services: return "搜索服务"
        case .users: return "搜索用户"
        }
    }
}

/// 采样频率。
enum UpdateSpeed: String, CaseIterable, Identifiable {
    case high, normal, often, low, normally, paused

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "高（每 0.5 秒）"
        case .normal: return "正常（每 1 秒）"
        case .often: return "经常（每 2 秒）"
        case .low: return "低（每 4 秒）"
        case .normally: return "一般（每 5 秒）"
        case .paused: return "已暂停"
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

/// 菜单栏（托盘）图标显示的内容。
enum MenuBarLabelStyle: String, CaseIterable, Identifiable {
    case icon, cpu, cpuAndMemory, cpuGraph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: return "只显示图标"
        case .cpu: return "图标和 CPU 百分比"
        case .cpuAndMemory: return "CPU 和内存百分比"
        case .cpuGraph: return "CPU 历史小图"
        }
    }
}

/// Dock 图标显示的内容（对应活动监视器「显示 › Dock 图标」）。
enum DockIconMode: String, CaseIterable, Identifiable {
    case appIcon, cpuUsage, cpuHistory, memory, network, disk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appIcon: return "应用图标"
        case .cpuUsage: return "显示 CPU 使用率"
        case .cpuHistory: return "显示 CPU 历史记录"
        case .memory: return "显示内存使用率"
        case .network: return "显示网络使用率"
        case .disk: return "显示磁盘活动"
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
    static let dockIconMode = "dockIconMode"
    static let activityFilter = "activityFilter"
    static let processLens = "processLens"
    static let processLayout = "processLayout"
    static let lensColumnsPrefix = "lensColumns.v1."
    static let showSummary = "showLensSummary"
    static let alerts = "alertSettings"
    static let launchHiddenAtLogin = "launchHiddenAtLogin"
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
    /// 主窗口关闭、在后台运行时继续记录资源用量。默认关闭。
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
    @Published var dockIconMode: DockIconMode {
        didSet { defaults.set(dockIconMode.rawValue, forKey: SettingsKeys.dockIconMode) }
    }
    /// 作为登录项启动时只在菜单栏运行、不打开主窗口。默认关闭。
    @Published var launchHiddenAtLogin: Bool {
        didSet { defaults.set(launchHiddenAtLogin, forKey: SettingsKeys.launchHiddenAtLogin) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        updateSpeed = UpdateSpeed(rawValue: defaults.string(forKey: SettingsKeys.updateSpeed) ?? "") ?? .normal
        cpuMode = CPUPercentMode(rawValue: defaults.string(forKey: SettingsKeys.cpuMode) ?? "") ?? .totalCapacity
        heatColoring = defaults.object(forKey: SettingsKeys.heatColoring) as? Bool ?? true
        alwaysOnTop = defaults.bool(forKey: SettingsKeys.alwaysOnTop)
        historyEnabled = defaults.object(forKey: SettingsKeys.historyEnabled) as? Bool ?? true
        let days = defaults.integer(forKey: SettingsKeys.historyRetentionDays)
        historyRetentionDays = days > 0 ? days : 30
        historyInBackground = defaults.bool(forKey: SettingsKeys.historyInBackground)
        if let data = defaults.data(forKey: SettingsKeys.alerts), let decoded = try? JSONDecoder().decode(AlertSettings.self, from: data) {
            alerts = decoded
        } else {
            alerts = AlertSettings()
        }
        menuBarLabel = MenuBarLabelStyle(rawValue: defaults.string(forKey: SettingsKeys.menuBarLabel) ?? "") ?? .cpu
        dockIconMode = DockIconMode(rawValue: defaults.string(forKey: SettingsKeys.dockIconMode) ?? "") ?? .appIcon
        launchHiddenAtLogin = defaults.bool(forKey: SettingsKeys.launchHiddenAtLogin)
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
