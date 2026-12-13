import AppKit
import Foundation
import RunvitraCore

public enum RunningApps {
    /// 当前运行的应用。NSWorkspace.runningApplications 可以在后台线程读取（结果原子返回）。
    public static func descriptors() -> [AppDescriptor] {
        var cache = DescriptorCache()
        return cache.snapshot()
    }

    /// 仅由采样队列持有。NSRunningApplication 的相等性区分同一 PID 的不同启动实例。
    struct DescriptorCache {
        private typealias Entry = (app: NSRunningApplication, descriptor: AppDescriptor)
        private var previous: [Int32: Entry] = [:]

        mutating func snapshot() -> [AppDescriptor] {
            let apps = NSWorkspace.shared.runningApplications
            var next: [Int32: Entry] = [:]
            next.reserveCapacity(apps.count)
            var result: [AppDescriptor] = []
            result.reserveCapacity(apps.count)
            for app in apps {
                let pid = app.processIdentifier
                guard pid > 0, !app.isTerminated else { continue }
                let regular = app.activationPolicy == .regular
                var descriptor: AppDescriptor
                // 同一个对象直接命中；对象更换时仍由 AppKit 核验启动实例，不能只比较 PID。
                if let cached = previous[pid], cached.app === app || cached.app.isEqual(app) {
                    descriptor = cached.descriptor
                    descriptor.isRegular = regular
                    next[pid] = (app, descriptor)
                } else {
                    let bundle = app.bundleURL
                    let executable = app.executableURL
                    let name = app.localizedName ?? bundle?.deletingPathExtension().lastPathComponent
                        ?? executable?.lastPathComponent ?? "PID \(pid)"
                    descriptor = AppDescriptor(pid: pid, bundleIdentifier: app.bundleIdentifier, name: name,
                                               bundlePath: bundle?.path, executablePath: executable?.path,
                                               isRegular: regular)
                    if app.isFinishedLaunching { next[pid] = (app, descriptor) }
                }
                result.append(descriptor)
            }
            previous = next
            return result
        }
    }
}
