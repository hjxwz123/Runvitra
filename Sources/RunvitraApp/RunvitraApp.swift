import AppKit
import SwiftUI
import RunvitraCore

@main
struct RunvitraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true

    init() {
        AppSettings.registerDefaults()
    }

    var body: some Scene {
        Window("Runvitra", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            AppCommands(model: model, settings: model.settings)
        }

        Window("CPU 使用率", id: FloatingWindowID.cpuUsage) {
            CPUUsageWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 220, height: 180)
        .windowResizability(.contentMinSize)

        Window("CPU 历史记录", id: FloatingWindowID.cpuHistory) {
            CPUHistoryWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 380, height: 320)

        Window("GPU 历史记录", id: FloatingWindowID.gpuHistory) {
            GPUHistoryWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 340, height: 220)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.settings)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarOverview()
                .environmentObject(model)
                .environmentObject(model.settings)
        } label: {
            MenuBarLabel(model: model, settings: model.settings, performance: model.performance)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = Self.currentEventIsLoginLaunch()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.applicationDidLaunch(asLoginItem: launchedAsLoginItem || Self.currentEventIsLoginLaunch())
    }

    /// 系统以登录项打开应用时，在「打开应用」Apple 事件里带上 keyAELaunchedAsLogInItem。
    private static func currentEventIsLoginLaunch() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 只有显示菜单栏图标并选择「关闭主窗口后继续在菜单栏运行」（或这次是登录时在菜单栏启动）时，
        // 关闭主窗口才不退出。
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: SettingsKeys.showMenuBarExtra) else { return true }
        return !(defaults.bool(forKey: SettingsKeys.keepRunningInMenuBar) || AppModel.shared.launchedHiddenAtLogin)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.willTerminate()
    }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("运行新任务…") { model.showRunTask = true }
                .keyboardShortcut("n")
        }
        CommandGroup(after: .sidebar) {
            ForEach(Page.allCases) { page in
                Button(page.title) { model.page = page }
                    .keyboardShortcut(page.shortcut, modifiers: .command)
            }
            Divider()
            Picker("更新速度", selection: $settings.updateSpeed) {
                ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
            }
            Button("立即刷新") { model.refreshNow() }
                .keyboardShortcut("r")
            Toggle("按类型分组", isOn: $settings.groupByType)
            Toggle("窗口置顶", isOn: $settings.alwaysOnTop)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu("进程") {
            Button("退出") { model.requestTermination(kind: .quit) }
                .keyboardShortcut("e")
                .disabled(!model.canTerminateSelection)
            Button("强制退出…") { model.requestTermination(kind: .forceKill) }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(!model.canTerminateSelection)
            Divider()
            Button("在访达中显示") { model.revealInFinder(model.selectedRecords) }
                .disabled(model.selectedRecords.isEmpty)
            Button("转到详细信息") {
                if let r = model.selectedRecords.first { model.showDetails(for: r) }
            }
            .disabled(model.selectedRecords.count != 1)
            Menu("向进程发送信号") {
                ForEach(ProcessSignal.menuOrder) { s in
                    Button(s.title) { model.requestSignal(s) }
                }
            }
            .disabled(model.selectedRecords.isEmpty)
            Button("检查进程") {
                if let r = model.selectedRecords.first { model.inspect(r.identity) }
            }
            .keyboardShortcut("i")
            .disabled(model.selectedRecords.count != 1)
            Divider()
            Button("对所选进程运行 Spindump…") {
                if let r = model.selectedRecords.first { model.diagnostics.spindump(target: r, model: model) }
            }
            .disabled(model.selectedRecords.count != 1 || model.diagnostics.isBusy)
            Button("对所有进程运行 Spindump…") { model.diagnostics.spindump(target: nil, model: model) }
                .disabled(model.diagnostics.isBusy)
            Button("收集系统诊断…") { model.diagnostics.sysdiagnose(model: model) }
                .disabled(model.diagnostics.isBusy)
            Divider()
            Button("导出当前快照为 CSV…") { model.exportCSV() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(before: .windowList) {
            Button("CPU 使用率") { openWindow(id: FloatingWindowID.cpuUsage) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("CPU 历史记录") { openWindow(id: FloatingWindowID.cpuHistory) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button("GPU 历史记录") { openWindow(id: FloatingWindowID.gpuHistory) }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Button("清除 CPU 历史记录") { model.performance.clearCPUHistory() }
            Divider()
            Picker("Dock 图标", selection: $settings.dockIconMode) {
                ForEach(DockIconMode.allCases) { Text($0.title).tag($0) }
            }
            Divider()
        }
    }
}
