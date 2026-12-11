import AppKit
import SwiftUI
import TaskScopeCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("常规", systemImage: "gearshape") }
            HistorySettings()
                .tabItem { Label("历史记录", systemImage: "clock.arrow.circlepath") }
            AlertSettingsView()
                .tabItem { Label("提醒", systemImage: "bell") }
            MenuBarSettings()
                .tabItem { Label("菜单栏", systemImage: "menubar.rectangle") }
            PrivacySettings()
                .tabItem { Label("隐私", systemImage: "hand.raised") }
        }
        .frame(width: 520)
        .padding(.vertical, 8)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Picker("更新速度", selection: $settings.updateSpeed) {
                ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
            }
            Picker("CPU 百分比", selection: $settings.cpuMode) {
                ForEach(CPUPercentMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("进程页按类型分组（应用 / 后台进程 / 系统进程）", isOn: $settings.groupByType)
            Toggle("按用量给 CPU、内存单元格加底色", isOn: $settings.heatColoring)
            Toggle("窗口置顶", isOn: $settings.alwaysOnTop)
            Picker("Dock 图标", selection: $settings.dockIconMode) {
                ForEach(DockIconMode.allCases) { Text($0.title).tag($0) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct HistorySettings: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = false

    var body: some View {
        Form {
            Toggle("在 TaskScope 运行时记录应用历史", isOn: $settings.historyEnabled)
            Toggle("主窗口关闭后继续在后台记录", isOn: $settings.historyInBackground)
                .disabled(!(showMenuBarExtra && keepRunning))
            Text(showMenuBarExtra && keepRunning
                 ? "开启后，只要 TaskScope 还在菜单栏运行，就会继续记录。默认关闭。"
                 : "需要先在「菜单栏」中开启「关闭主窗口后继续在菜单栏运行」：否则关闭主窗口时 TaskScope 会退出。")
                .font(.caption).foregroundStyle(.secondary)
            Stepper("保留 \(settings.historyRetentionDays) 天", value: $settings.historyRetentionDays, in: 1...90)
            Text("历史只包含 TaskScope 自己采集到的数据。最近 48 小时按小时保存，更早的按天合并。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct AlertSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Toggle("CPU 或内存持续过高时提醒", isOn: $settings.alerts.enabled)
            Group {
                LabeledContent("单个应用 / 进程 CPU 高于") {
                    HStack {
                        Slider(value: $settings.alerts.processCPUPercent, in: 10...(settings.cpuMode == .perCore ? 800 : 100), step: 5)
                        Text(Format.percent(settings.alerts.processCPUPercent, digits: 0)).monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                LabeledContent("单个应用 / 进程内存高于") {
                    HStack {
                        Slider(value: memoryGB, in: 0.5...64, step: 0.5)
                        Text(Format.fixed(memoryGB.wrappedValue, 1) + " GB").monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
                LabeledContent("整机 CPU 高于") {
                    HStack {
                        Slider(value: $settings.alerts.systemCPUPercent, in: 10...100, step: 5)
                        Text(Format.percent(settings.alerts.systemCPUPercent, digits: 0)).monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                LabeledContent("整机内存已用高于") {
                    HStack {
                        Slider(value: $settings.alerts.systemMemoryPercent, in: 10...100, step: 5)
                        Text(Format.percent(settings.alerts.systemMemoryPercent, digits: 0)).monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                Stepper("持续 \(Int(settings.alerts.sustainSeconds)) 秒后提醒", value: $settings.alerts.sustainSeconds, in: 10...600, step: 10)
                Stepper("同一对象至少间隔 \(Int(settings.alerts.cooldownSeconds / 60)) 分钟", value: $settings.alerts.cooldownSeconds, in: 60...7200, step: 60)
            }
            .disabled(!settings.alerts.enabled)
            Text("CPU 阈值的单位跟随「常规」中的 CPU 百分比设置。只在 TaskScope 运行并采样时检查。通知状态：\(model.alerts.notificationStatus)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var memoryGB: Binding<Double> {
        Binding(
            get: { Double(settings.alerts.processMemoryBytes) / 1_073_741_824 },
            set: { settings.alerts.processMemoryBytes = UInt64($0 * 1_073_741_824) }
        )
    }
}

private struct MenuBarSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = false

    var body: some View {
        Form {
            Toggle("显示菜单栏图标", isOn: $showMenuBarExtra)
            Picker("图标内容", selection: $settings.menuBarLabel) {
                ForEach(MenuBarLabelStyle.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!showMenuBarExtra)
            Toggle("关闭主窗口后继续在菜单栏运行", isOn: $keepRunning)
                .disabled(!showMenuBarExtra)
            Text("菜单栏图标在 TaskScope 运行时显示，点按可查看 CPU、内存、网络、磁盘和占用最高的进程。「继续在菜单栏运行」默认关闭：关闭主窗口即退出 TaskScope；开启后，关闭主窗口时 TaskScope 留在菜单栏继续采样，可从菜单栏重新打开主窗口。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Text("TaskScope 的所有数据只保存在本机，不上传，不包含统计或遥测代码。")
            LabeledContent("应用历史") {
                Button("在访达中显示") {
                    let url = model.history.fileURL
                    if FileManager.default.fileExists(atPath: url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        NSWorkspace.shared.open(url.deletingLastPathComponent())
                    }
                }
            }
            Text(model.history.fileURL.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Text("设置保存在 UserDefaults（偏好设置）中。TaskScope 不需要管理员权限，不安装后台服务或内核扩展。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
