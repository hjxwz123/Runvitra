import AppKit
import Foundation

/// 仅用于 CI：`TaskScope --ui-snapshot <目录>` 依次打开每个页面，用浅色和深色外观各截一张
/// 窗口图（只截 TaskScope 自己的窗口，不需要屏幕录制权限），然后退出。
@MainActor
final class SnapshotDriver {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static func fromCommandLine() -> SnapshotDriver? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--ui-snapshot"), index + 1 < args.count else { return nil }
        return SnapshotDriver(directory: URL(fileURLWithPath: args[index + 1], isDirectory: true))
    }

    func start(model: AppModel) {
        Task { @MainActor [weak model] in
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let model else { return }
            var log: [String] = []
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                NSApp.appearance = NSAppearance(named: appearance)
                for page in Page.allCases {
                    model.page = page
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    let name = "\(page.rawValue)-\(appearance == .aqua ? "light" : "dark").png"
                    let ok = self.capture(window: model.window, to: self.directory.appendingPathComponent(name))
                    log.append("\(name): \(ok ? "ok" : "failed")")
                }
            }
            // 运行新任务面板。
            model.page = .processes
            model.showRunTask = true
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let sheetOK = self.capture(window: model.window?.attachedSheet ?? model.window, to: self.directory.appendingPathComponent("run-task-dark.png"))
            log.append("run-task-dark.png: \(sheetOK ? "ok" : "failed")")
            model.showRunTask = false

            let summary = log.joined(separator: "\n") + "\nprocesses=\(model.store.processCount) denied=\(model.store.deniedCount)\n"
            try? summary.write(to: self.directory.appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)
            model.willTerminate()
            // 截图模式结束后直接退出（打开过面板时 NSApp.terminate 可能被推迟）。
            exit(0)
        }
    }

    private func capture(window: NSWindow?, to url: URL) -> Bool {
        guard let window, let view = window.contentView?.superview ?? window.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return false }
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
