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

/// 管道可能把一行拆成多块，或在同一块中返回两次采样。按表头和进程数切分完整表格。
struct TopStreamDecoder {
    private var pending = Data()
    private var table = Data()
    private var remaining: Int?
    private var hasPrevious = false
    private var headerTime: String?

    mutating func append(_ data: Data, publish: (String, Bool) -> Void) {
        appendTimed(data) { text, previous, _ in publish(text, previous) }
    }

    mutating func appendTimed(_ data: Data, publish: (String, Bool, String?) -> Void) {
        pending.append(data)
        while let end = pending.firstIndex(of: 10) {
            let line = pending[..<end]
            defer { pending.removeFirst(line.count + 1) }
            if line.starts(with: "Processes:".utf8) {
                // 采样期间进程可能退出，实际行数偶尔小于顶部报告的数量。
                if !table.isEmpty { finish(publish) }
                headerTime = nil
                remaining = String(decoding: line, as: UTF8.self).split(separator: " ").dropFirst().first.flatMap { Int($0) }
            } else if table.isEmpty, line.count >= 19, line.dropFirst(4).first == 47 {
                headerTime = String(decoding: line.prefix(19), as: UTF8.self)
            } else if line.starts(with: "PID ".utf8) || line.starts(with: "PID\t".utf8) {
                if !table.isEmpty { finish(publish) }
                table.append(line)
                table.append(10)
            } else if !table.isEmpty && !line.isEmpty {
                table.append(line)
                table.append(10)
                remaining? -= 1
                if remaining == 0 { finish(publish) }
            }
        }
    }

    private mutating func finish(_ publish: (String, Bool, String?) -> Void) {
        publish(String(decoding: table, as: UTF8.self), hasPrevious, headerTime)
        hasPrevious = true
        table.removeAll(keepingCapacity: true)
        remaining = nil
    }
}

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
        public var sampleTime: TimeInterval?
        public var sampleDate: Date?
    }

    private let queue = DispatchQueue(label: "Runvitra.top", qos: .utility)
    private let lock = NSLock()
    private var latest: [Int32: TopProcessStats]?
    private var keys = TopParser.statsKeys
    private var failures = 0
    private var disabled = false
    private var running = false
    private var lastStart = -TimeInterval.infinity
    private var generation: UInt64 = 0
    private var sampleTime: TimeInterval?
    private var sampleDate: Date?
    private var stream: Process?
    private var streamID: UUID?
    private var streamLastUpdate: TimeInterval = 0
    private var streamFailed = false

    /// 两次采样之间至少间隔的秒数。
    public var minimumInterval: TimeInterval = 6
    /// 各视图均优先使用连续样本原生的 %CPU，POWER 只在能耗视图发布。
    public var wantsPower = false

    public init() {
        if !FileManager.default.isExecutableFile(atPath: TopParser.executable) { disabled = true }
    }

    public func configure(interval: TimeInterval, wantsPower: Bool) {
        lock.lock()
        if interval != minimumInterval || self.wantsPower != wantsPower { stopStreamLocked() }
        minimumInterval = interval
        if wantsPower && !self.wantsPower { lastStart = -.infinity }
        self.wantsPower = wantsPower
        lock.unlock()
    }

    /// 导出和暂停时的手动刷新都需要两张间隔一秒的表。以启动时刻保守校验 PID。
    static func readOnce() -> Snapshot {
        for keys in [TopParser.statsKeys, TopParser.fallbackStatsKeys] {
            let date = Date()
            let time = ProcessInfo.processInfo.systemUptime
            if let out = ToolRunner.output(executable: TopParser.executable, arguments: TopParser.arguments(keys: keys), timeout: 6),
               let stats = TopParser.parse(out), !stats.isEmpty {
                return Snapshot(stats: stats, status: .measured, sampleTime: time, sampleDate: date)
            }
        }
        return Snapshot(stats: nil, status: .unavailable)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        stopStreamLocked()
        generation &+= 1
        latest = nil
        sampleTime = nil
        sampleDate = nil
        running = false
        lastStart = -.infinity
    }

    public func stopPowerStream() {
        stopStream()
    }

    func stopStream() {
        lock.lock()
        defer { lock.unlock() }
        stopStreamLocked()
    }

    private func stopStreamLocked() {
        guard streamID != nil else { return }
        streamID = nil
        if let stream, stream.isRunning { stream.terminate() }
        stream = nil
        lastStart = -.infinity
    }

    /// 返回最近一次结果，并在需要时在后台触发下一次采集。
    public func snapshot(allowPowerStream: Bool = true, allowRegularStream: Bool = false) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        if disabled { return Snapshot(stats: nil, status: .unsupported) }
        let now = ProcessInfo.processInfo.systemUptime
        let continuous = wantsPower ? allowPowerStream : allowRegularStream
        if continuous && !streamFailed {
            if streamID == nil {
                let id = UUID()
                let interval = max(1, Int(ceil(minimumInterval)))
                let keys = self.keys
                let power = wantsPower
                streamID = id
                streamLastUpdate = now
                queue.async { [weak self] in self?.runStream(id: id, interval: interval, keys: keys, power: power) }
            } else if now - streamLastUpdate > max(12, minimumInterval * 3) {
                streamFailed = true
                stopStreamLocked()
            }
        } else {
            stopStreamLocked()
        }
        if streamID == nil, !running, now - lastStart >= minimumInterval {
            running = true
            lastStart = now
            let samples = wantsPower ? 2 : 1
            let token = generation
            queue.async { [weak self] in self?.runOnce(samples: samples, token: token) }
        }
        guard let latest else { return Snapshot(stats: nil, status: .pending) }
        return Snapshot(stats: latest, status: .measured, sampleTime: sampleTime, sampleDate: sampleDate)
    }

    /// 持续刷新时复用 top 的进程与采样基准；暂停更新或切换 top 采样档位时结束它。
    private func runStream(id: UUID, interval: Int, keys: [String], power: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TopParser.executable)
        process.arguments = ["-l", "0", "-s", String(interval), "-stats", keys.joined(separator: ",")]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        lock.lock()
        guard streamID == id else { lock.unlock(); return }
        do {
            try process.run()
            stream = process
        } catch {
            streamID = nil
            streamFailed = true
            lock.unlock()
            return
        }
        lock.unlock()

        let firstPossibleDate = Date()
        var decoder = TopStreamDecoder()
        // header 给出数据的采集时刻。管道积压、短表延后交付均不改变 %CPU 或历史时间基准。
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy/MM/dd HH:mm:ss"
        while true {
            let hasData = autoreleasepool {
                let data = output.fileHandleForReading.availableData
                guard !data.isEmpty else { return false }
                decoder.appendTimed(data) { table, hasPrevious, timestamp in
                    guard let stats = TopParser.parse(table, hasPreviousSample: hasPrevious, includePower: power),
                          !stats.isEmpty else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    let wall = Date()
                    let date = max(firstPossibleDate, timestamp.flatMap { clock.date(from: $0) } ?? wall)
                    lock.lock()
                    defer { lock.unlock() }
                    guard streamID == id else { return }
                    sampleDate = date
                    sampleTime = now - max(0, wall.timeIntervalSince(date))
                    latest = stats
                    streamLastUpdate = now
                }
                return true
            }
            if !hasData { break }
        }
        process.waitUntilExit()

        lock.lock()
        defer { lock.unlock() }
        if streamID == id {
            stream = nil
            streamID = nil
            streamFailed = true
            lastStart = -.infinity
        }
    }

    private func runOnce(samples: Int, token: UInt64) {
        lock.lock()
        let keys = self.keys
        lock.unlock()
        let started = ProcessInfo.processInfo.systemUptime
        let date = Date()
        let output = ToolRunner.output(executable: TopParser.executable, arguments: TopParser.arguments(keys: keys, samples: samples), timeout: 6)
        let parsed = output.flatMap { TopParser.parse($0) }
        lock.lock()
        guard token == generation else { lock.unlock(); return }
        defer {
            running = false
            lock.unlock()
        }
        guard let parsed, !parsed.isEmpty else {
            latest = nil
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
        sampleTime = started
        sampleDate = date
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
