import Foundation
import RunvitraCore

// MARK: - 运行系统工具

enum ToolRunner {
    /// 运行一次命令行工具（不经过 shell），超时则结束它。返回退出码为 0 时的标准输出。
    static func output(executable: String, arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { if process.isRunning { process.terminate() } }
        timer.resume()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - top

/// 定期在后台运行系统自带的 `/usr/bin/top`，读取所有进程的被压缩内存、Mach 端口数、
/// 能耗分数，以及 libproc 无权限读取的其他用户进程的 CPU、内存和线程数。
///
/// top 是 setuid root 的系统工具，并带有 `com.apple.system-task-ports.read` 权利，
/// 所以普通用户运行它也能读到这些数据。Runvitra 本身不提权、不安装辅助程序。
public final class TopMonitor: @unchecked Sendable {
    public struct Snapshot: Sendable {
        public var stats: [Int32: TopProcessStats]?
        /// stats 为 nil 时的原因：等待首次采样或不支持。
        public var status: MeasurementStatus
    }

    private let queue = DispatchQueue(label: "Runvitra.top", qos: .utility)
    private let lock = NSLock()
    private var latest: [Int32: TopProcessStats]?
    private var keys = TopParser.statsKeys
    private var failures = 0
    private var disabled = false
    private var running = false
    private var lastStart = -TimeInterval.infinity
    private var cpuTracker = TopCPUTracker()

    /// 两次运行之间至少间隔的秒数。
    public var minimumInterval: TimeInterval = 6
    /// 是否需要能耗分数：需要时 top 采样两次（约 1 秒），否则只采样一次，工作量减半。
    public var wantsPower = false

    public init() {
        if !FileManager.default.isExecutableFile(atPath: TopParser.executable) { disabled = true }
    }

    public func configure(interval: TimeInterval, wantsPower: Bool) {
        lock.lock()
        minimumInterval = interval
        let switchedToPower = wantsPower && !self.wantsPower
        self.wantsPower = wantsPower
        // 刚打开能耗视图：尽快补上能耗分数，不等满一个周期。
        if switchedToPower { lastStart = -.infinity }
        lock.unlock()
    }

    /// 返回最近一次结果，并在需要时在后台触发下一次采集。
    public func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        if disabled { return Snapshot(stats: nil, status: .unsupported) }
        let now = ProcessInfo.processInfo.systemUptime
        if !running, now - lastStart >= minimumInterval {
            running = true
            lastStart = now
            let samples = wantsPower ? 2 : 1
            queue.async { [weak self] in self?.runOnce(samples: samples) }
        }
        guard let latest else { return Snapshot(stats: nil, status: .pending) }
        return Snapshot(stats: latest, status: .measured)
    }

    private func runOnce(samples: Int) {
        lock.lock()
        let keys = self.keys
        lock.unlock()
        let output = ToolRunner.output(executable: TopParser.executable, arguments: TopParser.arguments(keys: keys, samples: samples), timeout: 6)
        var parsed = output.flatMap(TopParser.parse)
        lock.lock()
        defer {
            running = false
            lock.unlock()
        }
        if parsed != nil { cpuTracker.fill(&parsed!, at: ProcessInfo.processInfo.systemUptime) }
        guard let parsed, !parsed.isEmpty else {
            failures += 1
            if keys == TopParser.statsKeys {
                // 旧系统可能不认识 purg：去掉它再试。
                self.keys = TopParser.fallbackStatsKeys
            } else if failures >= 4 && latest == nil {
                disabled = true
            }
            return
        }
        failures = 0
        latest = parsed
    }
}

// MARK: - 需要管理员权限的命令

/// 通过系统的管理员授权对话框运行 `PrivilegedCommand`。
///
/// 使用 AppleScript 的 `do shell script … with administrator privileges`（由 osascript 执行）：
/// 每次都由用户在系统对话框中输入管理员密码，Runvitra 不保存密码、不安装常驻的特权辅助程序。
/// （唯一的例外是用户主动开启的「免密码风扇调节」：授权一次，安装一个只接受风扇命令的 setuid 助手。）
/// 命令只来自 `PrivilegedCommand` 的固定模板，参数全部转义。
public enum PrivilegedRunner {
    public enum Outcome: Sendable, Equatable {
        case succeeded(path: String)
        case cancelled
        case failed(String)
    }

    /// 自检模式下（CI 虚拟机没有人输入密码）改用 `sudo -n`；需要无密码 sudo，否则直接失败。
    nonisolated(unsafe) public static var useNonInteractiveSudo = false

    /// 在后台运行，完成后在主线程回调。
    public static func run(_ command: PrivilegedCommand, prompt: String, completion: @escaping @MainActor @Sendable (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = runSynchronously(command, prompt: prompt)
            Task { @MainActor in completion(outcome) }
        }
    }

    static func runSynchronously(_ command: PrivilegedCommand, prompt: String) -> Outcome {
        let process = Process()
        if useNonInteractiveSudo {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            process.arguments = ["-n", "/bin/sh", "-c", command.shellScript]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let script = "do shell script " + ShellQuoting.appleScriptString(command.shellScript)
                + " with prompt " + ShellQuoting.appleScriptString(prompt)
                + " with administrator privileges"
            process.arguments = ["-e", script]
        }
        let err = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failed(error.localizedDescription) }
        let data = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == 0, command.outputPath.isEmpty || FileManager.default.fileExists(atPath: command.outputPath) {
            return .succeeded(path: command.outputPath)
        }
        // osascript：用户在授权对话框点了「取消」时报错误 -128。
        if message.contains("(-128)") || message.localizedCaseInsensitiveContains("User canceled") {
            return .cancelled
        }
        if message.isEmpty {
            return .failed(process.terminationStatus == 0 ? L("命令已结束，但没有生成结果文件。") : L("退出码 \(process.terminationStatus)"))
        }
        return .failed(message)
    }
}
