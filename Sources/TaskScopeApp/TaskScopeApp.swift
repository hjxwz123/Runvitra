import AppKit
import SwiftUI
import TaskScopeCore

@main
struct TaskScopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = false

    var body: some Scene {
        Window("TaskScope", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            AppCommands(model: model, settings: model.settings)
        }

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
            Label("TaskScope", systemImage: "cpu")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 菜单栏概览开启时，关闭主窗口不退出。
        !UserDefaults.standard.bool(forKey: SettingsKeys.showMenuBarExtra)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.willTerminate()
    }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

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
            Button("结束任务") { model.requestTermination(kind: .quit) }
                .keyboardShortcut("e")
                .disabled(!model.canTerminateSelection)
            Button("强制结束…") { model.requestTermination(kind: .forceKill) }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(!model.canTerminateSelection)
            Divider()
            Button("在访达中显示") { model.revealInFinder(model.selectedRecords) }
                .disabled(model.selectedRecords.isEmpty)
            Button("转到详细信息") {
                if let r = model.selectedRecords.first { model.showDetails(for: r) }
            }
            .disabled(model.selectedRecords.count != 1)
            Divider()
            Button("导出当前快照为 CSV…") { model.exportCSV() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
    }
}
