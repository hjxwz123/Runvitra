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
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1180, height: 760)
        .commands {
            AppCommands(model: model, settings: model.settings)
        }

        Window(L("CPU 使用率"), id: FloatingWindowID.cpuUsage) {
            CPUUsageWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 220, height: 180)
        .windowResizability(.contentMinSize)

        Window(L("CPU 历史记录"), id: FloatingWindowID.cpuHistory) {
            CPUHistoryWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 380, height: 320)

        Window(L("GPU 历史记录"), id: FloatingWindowID.gpuHistory) {
            GPUHistoryWindow()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 340, height: 220)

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
        AppModel.shared.applyAppearance()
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

    /// 关闭主窗口不退出：只要菜单栏图标在，Runvitra 就留在后台，从菜单栏图标的「退出」或 ⌘Q 退出。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppModel.shared.keepsRunningInBackground
    }

    /// 在访达或程序坞里再次打开 Runvitra：显示主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppModel.shared.showMainWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        guard model.thermal.curve != nil else { return .terminateNow }
        model.thermal.finishBeforeQuit { ok in
            sender.reply(toApplicationShouldTerminate: ok)
            if !ok {
                model.page = .performance
                model.performanceDevice = PerfDevice.thermal.id
                model.showMainWindow()
            }
        }
        return .terminateLater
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
        CommandGroup(replacing: .appInfo) {
            Button(L("关于 Runvitra")) { model.page = .about; model.showMainWindow() }
            Button(L("检查更新…")) {
                model.page = .about
                model.showMainWindow()
                Task { await model.updates.check() }
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button(L("设置…")) { model.openSettingsPage() }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(L("运行新任务…")) { model.showRunTask = true }
                .keyboardShortcut("n")
        }
        CommandGroup(after: .sidebar) {
            ForEach(Page.allCases.filter { $0 != .settings }) { page in
                Button(page.title) { model.page = page }
                    .keyboardShortcut(page.shortcut, modifiers: .command)
            }
            Divider()
            Picker(L("更新速度"), selection: $settings.updateSpeed) {
                ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
            }
            Button(L("立即刷新")) { model.refreshNow() }
                .keyboardShortcut("r")
            Picker(L("排列方式"), selection: $model.processLayout) {
                ForEach(ProcessLayout.allCases) { Text($0.title).tag($0) }
            }
            Toggle(L("窗口置顶"), isOn: $settings.alwaysOnTop)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu(L("进程")) {
            Button(L("退出")) { model.requestTermination(kind: .quit) }
                .keyboardShortcut("e")
                .disabled(!model.canTerminateSelection)
            Button(L("强制退出…")) { model.requestTermination(kind: .forceKill) }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(!model.canTerminateSelection)
            Divider()
            Button(L("在访达中显示")) { model.revealInFinder(model.selectedRecords) }
                .disabled(model.selectedRecords.isEmpty)
            Menu(L("向进程发送信号")) {
                ForEach(ProcessSignal.menuOrder) { s in
                    Button(s.title) { model.requestSignal(s) }
                }
            }
            .disabled(!model.canTerminateSelection)
            Button(model.showInspector ? L("隐藏检查器") : L("显示检查器")) {
                model.page = .processes
                model.showInspector.toggle()
            }
            .keyboardShortcut("i")
            Divider()
            Button(L("对所选进程运行 Spindump…")) {
                if let r = model.selectedRecords.first { model.diagnostics.spindump(target: r, model: model) }
            }
            .disabled(model.selectedRecords.count != 1 || model.diagnostics.isBusy)
            Button(L("对所有进程运行 Spindump…")) { model.diagnostics.spindump(target: nil, model: model) }
                .disabled(model.diagnostics.isBusy)
            Button(L("收集系统诊断…")) { model.diagnostics.sysdiagnose(model: model) }
                .disabled(model.diagnostics.isBusy)
            Divider()
            Button(L("导出当前快照为 CSV…")) { model.exportCSV() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(before: .windowList) {
            Button(L("CPU 使用率")) { openWindow(id: FloatingWindowID.cpuUsage) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button(L("CPU 历史记录")) { openWindow(id: FloatingWindowID.cpuHistory) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button(L("GPU 历史记录")) { openWindow(id: FloatingWindowID.gpuHistory) }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Button(L("清除 CPU 历史记录")) { model.clearCPUHistory() }
            Divider()
            Picker(L("Dock 图标"), selection: $settings.dockIconMode) {
                ForEach(DockIconMode.allCases) { Text($0.title).tag($0) }
            }
            Divider()
        }
    }
}
