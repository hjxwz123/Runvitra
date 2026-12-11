import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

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
        .frame(minHeight: 460)
        .padding(.vertical, 8)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = true

    var body: some View {
        Form {
            Section("启动与后台") {
                LaunchAtLoginRow(startup: model.startup)
                Toggle("登录时只在菜单栏运行", isOn: $settings.launchHiddenAtLogin)
                    .disabled(!showMenuBarExtra)
                Toggle("关闭窗口后在后台运行", isOn: $keepRunning)
                    .disabled(!showMenuBarExtra)
                    .help("关闭主窗口时 Runvitra 留在菜单栏；从菜单栏图标或 ⌘Q 退出")
            }
            Section("显示") {
                Picker("更新速度", selection: $settings.updateSpeed) {
                    ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
                }
                Picker("CPU 百分比", selection: $settings.cpuMode) {
                    ForEach(CPUPercentMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("在 CPU、内存单元格里显示用量条", isOn: $settings.heatColoring)
                Toggle("窗口置顶", isOn: $settings.alwaysOnTop)
                Picker("Dock 图标", selection: $settings.dockIconMode) {
                    ForEach(DockIconMode.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 「登录时打开 Runvitra」：通过 SMAppService.mainApp 注册为登录项，只管理 Runvitra 自己。
private struct LaunchAtLoginRow: View {
    @ObservedObject var startup: StartupStore

    var body: some View {
        let status = startup.thisApp?.status
        VStack(alignment: .leading, spacing: 6) {
            Toggle("登录时打开 Runvitra", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: { startup.setThisApp(enabled: $0) }
            ))
            .disabled(startup.thisApp == nil)
            if startup.thisApp == nil {
                Text("需要以 Runvitra.app 运行")
                    .font(.caption).foregroundStyle(.secondary)
            } else if status == .requiresApproval {
                HStack {
                    Label("等待批准", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("登录项设置") { StartupItemsReader.openLoginItemsSettings() }
                        .controlSize(.small)
                }
            } else if let message = startup.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { startup.refreshThisApp() }
    }
}

private struct HistorySettings: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = true

    var body: some View {
        Form {
            Toggle("记录应用历史", isOn: $settings.historyEnabled)
            Toggle("在后台运行时也记录", isOn: $settings.historyInBackground)
                .disabled(!(showMenuBarExtra && keepRunning))
            Stepper("保留 \(settings.historyRetentionDays) 天", value: $settings.historyRetentionDays, in: 1...90)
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
            LabeledContent("通知", value: model.alerts.notificationStatus)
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

    var body: some View {
        Form {
            Toggle("显示菜单栏图标", isOn: $showMenuBarExtra)
            Picker("图标内容", selection: $settings.menuBarLabel) {
                ForEach(MenuBarLabelStyle.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!showMenuBarExtra)
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Text("数据只保存在本机，不上传。")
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
        }
        .formStyle(.grouped)
    }
}
