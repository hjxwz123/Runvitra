import AppKit
import Darwin
import Foundation
import RunvitraCore

/// 结束进程、调整优先级、采样调用栈。每个操作执行前都会重新核对 PID 与启动时间。
public enum ProcessControl {
    public enum Outcome: Equatable {
        /// 已发送请求（正常退出时应用可能还会询问是否保存）。
        case requested(String)
        case done(String)
        case refused(String)
        case failed(String)

        public var message: String {
            switch self {
            case .requested(let m), .done(let m), .refused(let m), .failed(let m): return m
            }
        }

        public var isSuccess: Bool {
            switch self {
            case .requested, .done: return true
            case .refused, .failed: return false
            }
        }
    }

    public static var ownPID: Int32 { getpid() }

    /// 正常退出或强制结束。
    /// - Parameters:
    ///   - target: 用户选中时记录的身份。
    ///   - name: 进程名（用于保护名单）。
    @MainActor
    public static func terminate(_ target: ProcessIdentity, name: String, kind: TerminationKind) -> Outcome {
        let check = TerminationGuard.check(
            target: target,
            name: name,
            current: ProcessSampler.lookupIdentity(pid: target.pid),
            ownPID: ownPID
        )
        guard check == .proceed else { return .refused(check.message) }

        let pid = target.pid
        if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            switch kind {
            case .quit:
                return app.terminate()
                    ? .requested(L("已请求「\(name)」退出。如果它有未保存的内容，可能会先询问你。"))
                    : .failed(L("无法向「\(name)」发送退出请求。可以尝试「强制结束」。"))
            case .forceKill:
                return app.forceTerminate()
                    ? .done(L("已强制结束「\(name)」。"))
                    : .failed(L("无法强制结束「\(name)」。"))
            }
        }

        let signal = kind == .quit ? SIGTERM : SIGKILL
        if kill(pid, signal) == 0 {
            return kind == .quit
                ? .requested(L("已向「\(name)」（PID \(pid)）发送 SIGTERM。"))
                : .done(L("已强制结束「\(name)」（PID \(pid)）。"))
        }
        return .failed(describe(errno: errno, pid: pid))
    }

    /// 发送信号（活动监视器「向进程发送信号」）。执行前同样核对 PID 与启动时间。
    public static func send(_ signal: ProcessSignal, to target: ProcessIdentity, name: String) -> Outcome {
        let check = TerminationGuard.check(
            target: target,
            name: name,
            current: ProcessSampler.lookupIdentity(pid: target.pid),
            ownPID: signal == .resume ? -1 : ownPID
        )
        guard check == .proceed else { return .refused(check.message) }
        if kill(target.pid, darwinSignal(signal)) == 0 {
            return .done(L("已向「\(name)」（PID \(target.pid)）发送 \(signal.name)。"))
        }
        return .failed(describe(errno: errno, pid: target.pid))
    }

    public static func darwinSignal(_ signal: ProcessSignal) -> Int32 {
        switch signal {
        case .hangup: return SIGHUP
        case .interrupt: return SIGINT
        case .quit: return SIGQUIT
        case .abort: return SIGABRT
        case .kill: return SIGKILL
        case .alarm: return SIGALRM
        case .terminate: return SIGTERM
        case .stop: return SIGSTOP
        case .resume: return SIGCONT
        case .user1: return SIGUSR1
        case .user2: return SIGUSR2
        }
    }

    /// 调整 nice 值。普通用户只能降低自己进程的优先级。
    public static func setPriority(_ target: ProcessIdentity, name: String, currentNice: Int32?, processUID: UInt32, level: PriorityLevel) -> Outcome {
        let decision = PriorityPolicy.decide(currentNice: currentNice, targetNice: level.nice, processUID: processUID, currentUID: getuid(), pid: target.pid, ownPID: ownPID)
        switch decision {
        case .unchanged: return .done(L("优先级没有变化。"))
        case .allowed: break
        default: return .refused(decision.message)
        }
        let check = TerminationGuard.check(target: target, name: name, current: ProcessSampler.lookupIdentity(pid: target.pid), ownPID: -1)
        guard check == .proceed else { return .refused(check.message) }
        if setpriority(PRIO_PROCESS, id_t(target.pid), level.nice) == 0 {
            return .done(L("已将「\(name)」的优先级设为\(level.title)。"))
        }
        return .failed(describe(errno: errno, pid: target.pid))
    }

    /// 读取当前 nice 值。
    public static func currentNice(pid: Int32) -> Int32? {
        errno = 0
        let value = getpriority(PRIO_PROCESS, id_t(pid))
        if value == -1 && errno != 0 { return nil }
        return value
    }

    /// 用 /usr/bin/sample 采样调用栈并写入文件。这不是内存转储；对其他用户或开启了
    /// Hardened Runtime 的进程，系统通常会拒绝。
    public static func sampleCallStacks(_ target: ProcessIdentity, name: String, seconds: Int, output: URL, completion: @escaping @Sendable (Outcome) -> Void) {
        let check = TerminationGuard.check(target: target, name: name, current: ProcessSampler.lookupIdentity(pid: target.pid), ownPID: -1)
        guard check == .proceed else {
            completion(.refused(check.message))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(target.pid), String(max(1, min(30, seconds))), "-file", output.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { p in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if p.terminationStatus == 0 && FileManager.default.fileExists(atPath: output.path) {
                completion(.done(L("采样报告已保存到 \(output.path)")))
            } else {
                completion(.failed(text.isEmpty ? L("sample 退出码 \(p.terminationStatus)") : String(text.suffix(400))))
            }
        }
        do {
            try process.run()
        } catch {
            completion(.failed(L("无法运行 /usr/bin/sample：\(error.localizedDescription)")))
        }
    }

    static func describe(errno code: Int32, pid: Int32) -> String {
        switch code {
        case EPERM: return L("权限不足：PID \(pid) 属于其他用户或受系统保护。Runvitra 不会提权执行。")
        case ESRCH: return L("PID \(pid) 已经不存在。")
        case EACCES: return L("权限不足（EACCES）。")
        default: return String(cString: strerror(code))
        }
    }
}

/// 打开应用、运行用户选定的可执行文件。参数以数组传递，不经过 shell，不以管理员身份运行。
public enum TaskLauncher {
    public enum LaunchError: LocalizedError {
        case notExecutable(String)
        case isDirectory(String)
        case notAnApplication(String)

        public var errorDescription: String? {
            switch self {
            case .notExecutable(let p): return L("「\(p)」不是可执行文件，或当前用户没有执行权限。")
            case .isDirectory(let p): return L("「\(p)」是一个文件夹。若要打开应用，请选择「打开应用」。")
            case .notAnApplication(let p): return L("「\(p)」不是应用（.app）。")
            }
        }
    }

    @MainActor
    public static func openApplication(at url: URL, arguments: [String], completion: @escaping (Result<Int32, Error>) -> Void) {
        guard url.pathExtension == "app" else {
            completion(.failure(LaunchError.notAnApplication(url.path)))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                if let error {
                    completion(.failure(error))
                } else {
                    completion(.success(app?.processIdentifier ?? 0))
                }
            }
        }
    }

    /// 按 Bundle ID 或名称查找应用。
    public static func findApplication(named query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) { return url }
        let fm = FileManager.default
        let name = trimmed.hasSuffix(".app") ? trimmed : trimmed + ".app"
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for root in roots {
            let candidate = (root as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: candidate) { return URL(fileURLWithPath: candidate) }
        }
        return nil
    }

    /// 运行可执行文件。标准输入输出接到 /dev/null；返回新进程的 PID。
    public static func runExecutable(at url: URL, arguments: [String], workingDirectory: URL?) throws -> Int32 {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw LaunchError.notExecutable(url.path)
        }
        if isDirectory.boolValue { throw LaunchError.isDirectory(url.path) }
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw LaunchError.notExecutable(url.path)
        }
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        if let workingDirectory { process.currentDirectoryURL = workingDirectory }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process.processIdentifier
    }
}
