import AppKit
import Darwin
import Foundation
import RunvitraCore

public enum RunningApps {
    /// 当前运行的应用。NSWorkspace.runningApplications 可以在后台线程读取（结果原子返回）。
    public static func descriptors() -> [AppDescriptor] {
        var cache = DescriptorCache()
        return cache.snapshot()
    }

    // macOS 没有公开的责任进程查询接口。只解析一次可选的系统符号；缺失时保持原分组。
    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsiblePID? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let address = dlsym(defaultHandle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(address, to: ResponsiblePID.self)
    }()

    /// 只在采样队列上查询少量系统 WebKit 服务。读完责任 PID 后重新核实双方身份，
    /// 不跨快照缓存 PID 关系；宿主退出、PID 复用或系统拒绝查询时宁可单列。
    static func webKitHosts(for records: [ProcessRecord]) -> [ProcessIdentity: ProcessIdentity] {
        guard let responsiblePID else { return [:] }
        var hosts: [ProcessIdentity: ProcessIdentity] = [:]
        for record in records where record.name.hasPrefix("com.apple.WebKit.") {
            guard ProcessGrouper.webKitServiceID(for: record.executablePath) != nil else { continue }
            let pid = responsiblePID(record.pid)
            guard pid > 1, pid != record.pid,
                  ProcessSampler.lookupIdentity(pid: record.pid) == .found(record.identity),
                  case .found(let host) = ProcessSampler.lookupIdentity(pid: pid) else { continue }
            hosts[record.identity] = host
        }
        return hosts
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
