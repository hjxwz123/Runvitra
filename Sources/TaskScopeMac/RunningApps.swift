import AppKit
import Foundation
import TaskScopeCore

public enum RunningApps {
    /// 当前运行的应用。NSWorkspace.runningApplications 可以在后台线程读取（结果原子返回）。
    public static func descriptors() -> [AppDescriptor] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            let pid = app.processIdentifier
            guard pid > 0, !app.isTerminated else { return nil }
            let name = app.localizedName
                ?? app.bundleURL?.deletingPathExtension().lastPathComponent
                ?? app.executableURL?.lastPathComponent
                ?? "PID \(pid)"
            return AppDescriptor(
                pid: pid,
                bundleIdentifier: app.bundleIdentifier,
                name: name,
                bundlePath: app.bundleURL?.path,
                executablePath: app.executableURL?.path,
                isRegular: app.activationPolicy == .regular
            )
        }
    }
}
