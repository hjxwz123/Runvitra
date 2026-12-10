import Combine
import Foundation
import SwiftUI
import TaskScopeCore

enum Page: String, CaseIterable, Identifiable, Hashable {
    case processes, performance, appHistory, startup, users, details, services

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processes: return "进程"
        case .performance: return "性能"
        case .appHistory: return "应用历史记录"
        case .startup: return "启动应用"
        case .users: return "用户"
        case .details: return "详细信息"
        case .services: return "服务"
        }
    }

    var systemImage: String {
        switch self {
        case .processes: return "square.grid.2x2"
        case .performance: return "waveform.path.ecg"
        case .appHistory: return "clock.arrow.circlepath"
        case .startup: return "power"
        case .users: return "person.2"
        case .details: return "list.bullet.rectangle"
        case .services: return "gearshape.2"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .processes: return "1"
        case .performance: return "2"
        case .appHistory: return "3"
        case .startup: return "4"
        case .users: return "5"
        case .details: return "6"
        case .services: return "7"
        }
    }

    var searchPrompt: String {
        switch self {
        case .processes, .details: return "搜索名称、PID、用户或路径"
        case .performance: return "搜索（性能页不使用）"
        case .appHistory: return "搜索应用"
        case .startup: return "搜索启动项"
        case .users: return "搜索用户"
        case .services: return "搜索服务标签或路径"
        }
    }
}

/// 与 Windows「更新速度」对应。
enum UpdateSpeed: String, CaseIterable, Identifiable {
    case high, normal, low, paused

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "高（每 0.5 秒）"
        case .normal: return "正常（每 1 秒）"
        case .low: return "低（每 4 秒）"
        case .paused: return "已暂停"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .high: return 0.5
        case .normal: return 1
        case .low: return 4
        case .paused: return nil
        }
    }
}

enum SettingsKeys {
    static let updateSpeed = "updateSpeed"
    static let cpuMode = "cpuPercentMode"
    static let groupByType = "groupByType"
    static let heatColoring = "heatColoring"
    static let alwaysOnTop = "alwaysOnTop"
    static let historyEnabled = "historyEnabled"
    static let historyRetentionDays = "historyRetentionDays"
    static let historyInBackground = "historyRecordInBackground"
    static let historyPaused = "historyPaused"
    static let showMenuBarExtra = "showMenuBarExtra"
    static let alerts = "alertSettings"
    static let processColumns = "processTableColumns"
    static let detailColumns = "detailTableColumns"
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
    @Published var groupByType: Bool {
        didSet { defaults.set(groupByType, forKey: SettingsKeys.groupByType) }
    }
    @Published var heatColoring: Bool {
        didSet { defaults.set(heatColoring, forKey: SettingsKeys.heatColoring) }
    }
    @Published var alwaysOnTop: Bool {
        didSet { defaults.set(alwaysOnTop, forKey: SettingsKeys.alwaysOnTop) }
    }
    /// 在 TaskScope 窗口打开时记录应用历史（默认开启，数据只保存在本机）。
    @Published var historyEnabled: Bool {
        didSet { defaults.set(historyEnabled, forKey: SettingsKeys.historyEnabled) }
    }
    @Published var historyRetentionDays: Int {
        didSet { defaults.set(historyRetentionDays, forKey: SettingsKeys.historyRetentionDays) }
    }
    /// 主窗口关闭后（仅菜单栏概览在运行时）继续记录。默认关闭。
    @Published var historyInBackground: Bool {
        didSet { defaults.set(historyInBackground, forKey: SettingsKeys.historyInBackground) }
    }
    @Published var alerts: AlertSettings {
        didSet {
            if let data = try? JSONEncoder().encode(alerts) { defaults.set(data, forKey: SettingsKeys.alerts) }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        updateSpeed = UpdateSpeed(rawValue: defaults.string(forKey: SettingsKeys.updateSpeed) ?? "") ?? .normal
        cpuMode = CPUPercentMode(rawValue: defaults.string(forKey: SettingsKeys.cpuMode) ?? "") ?? .totalCapacity
        groupByType = defaults.object(forKey: SettingsKeys.groupByType) as? Bool ?? true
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
    }

    var showMenuBarExtra: Bool { defaults.bool(forKey: SettingsKeys.showMenuBarExtra) }

    /// 读取保存的表格列配置（JSON）。
    func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
