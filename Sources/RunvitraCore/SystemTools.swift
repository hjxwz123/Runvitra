import Foundation

// 系统自带工具的输出解析和命令构造：
// - top：setuid root 且带 com.apple.system-task-ports.read 权利，普通用户运行也能读到
//   所有进程的 CPU、内存、被压缩内存、Mach 端口数、线程数和 POWER。
// - spindump / sysdiagnose：必须以 root 运行，由用户在系统授权对话框里输入管理员密码后执行。

// MARK: - top

/// top 报告的单个进程数据。读不到或格式不符的字段为 nil。
public struct TopProcessStats: Sendable, Equatable {
    /// %CPU，单个核心 = 100%（与活动监视器相同）。
    public var cpuPercent: Double?
    /// 累计 CPU 时间（TIME 列）。
    public var cpuTimeSeconds: Double?
    /// MEM：进程的物理内存占用（footprint）。
    public var memoryBytes: UInt64?
    /// CMPRS：被压缩的内存。
    public var compressedBytes: UInt64?
    /// #PORTS：Mach 端口数。
    public var ports: Int?
    /// #TH：线程数。
    public var threads: Int?
    /// POWER：top 计算的能耗分数。
    public var power: Double?
    /// PURG：可清除的内存。
    public var purgeableBytes: UInt64?

    public init(cpuPercent: Double? = nil, cpuTimeSeconds: Double? = nil, memoryBytes: UInt64? = nil,
                compressedBytes: UInt64? = nil, ports: Int? = nil, threads: Int? = nil, power: Double? = nil,
                purgeableBytes: UInt64? = nil) {
        self.cpuPercent = cpuPercent
        self.cpuTimeSeconds = cpuTimeSeconds
        self.memoryBytes = memoryBytes
        self.compressedBytes = compressedBytes
        self.ports = ports
        self.threads = threads
        self.power = power
        self.purgeableBytes = purgeableBytes
    }
}

public enum TopParser {
    public static let executable = "/usr/bin/top"
    /// 不包含 COMMAND 列（进程名可能含空格），按 PID 对应。
    public static let statsKeys = ["pid", "cpu", "time", "mem", "cmprs", "purg", "ports", "threads", "power"]
    /// 旧系统不认识 purg 时退回这一组。
    public static let fallbackStatsKeys = ["pid", "cpu", "time", "mem", "cmprs", "ports", "threads", "power"]

    /// 日志模式。采样两次、间隔 1 秒时，第二次采样的 %CPU 和 POWER 是这 1 秒内的实测值；
    /// 只采样一次时 top 的工作量减半，%CPU 由 `TopCPUTracker` 用两次运行之间 TIME 列的差值计算，没有 POWER。
    public static func arguments(keys: [String] = statsKeys, samples: Int = 2) -> [String] {
        samples >= 2 ? ["-l", "2", "-s", "1", "-stats", keys.joined(separator: ",")]
            : ["-l", "1", "-stats", keys.joined(separator: ",")]
    }

    /// 解析 top 日志模式的输出，返回最后一次采样的表格。只有一次采样时 %CPU 不可信，置为 nil。
    /// 返回 nil 表示没有找到可识别的表头。
    public static func parse(_ text: String, hasPreviousSample: Bool = false, includePower: Bool = true) -> [Int32: TopProcessStats]? {
        var sampleCount = 0
        var columns: [String: Int]?
        var current: [Int32: TopProcessStats] = [:]

        for line in text.split(whereSeparator: \.isNewline) {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = tokens.first else { continue }
            if first == "PID" {
                sampleCount += 1
                var map: [String: Int] = [:]
                for (i, name) in tokens.enumerated() { map[String(name)] = i }
                columns = map
                current.removeAll(keepingCapacity: true)
                continue
            }
            guard let columns, let pid = Int32(first), tokens.count >= columns.count else { continue }
            func field(_ name: String) -> String? {
                guard let i = columns[name], i < tokens.count else { return nil }
                return stripMarker(String(tokens[i]))
            }
            current[pid] = TopProcessStats(
                cpuPercent: field("%CPU").flatMap(Double.init),
                cpuTimeSeconds: field("TIME").flatMap(parseTime),
                memoryBytes: field("MEM").flatMap(parseBytes),
                compressedBytes: field("CMPRS").flatMap(parseBytes),
                ports: field("#PORTS").flatMap { Int($0) },
                threads: field("#TH").flatMap { Int($0.split(separator: "/").first ?? "") },
                power: includePower ? field("POWER").flatMap(Double.init) : nil,
                purgeableBytes: field("PURG").flatMap(parseBytes)
            )
        }
        guard columns != nil else { return nil }
        if sampleCount < 2 && !hasPreviousSample {
            // 只有一次采样时 %CPU 和 POWER 没有时间区间可言，top 填的是 0，不可信。
            for key in current.keys {
                current[key]?.cpuPercent = nil
                current[key]?.power = nil
            }
        }
        return current
    }

    /// top 在数值后面加 + / - 表示与上次相比的变化方向。
    static func stripMarker(_ s: String) -> String {
        var t = Substring(s)
        while let c = t.last, c == "+" || c == "-" { t = t.dropLast() }
        return String(t)
    }

    /// 「5137K」「82M」「1.5G」「0B」→ 字节（1024 进制）。
    public static func parseBytes(_ s: String) -> UInt64? {
        guard let unit = s.last else { return nil }
        let factor: Double
        switch unit {
        case "B": factor = 1
        case "K": factor = 1024
        case "M": factor = 1024 * 1024
        case "G": factor = 1024 * 1024 * 1024
        case "T": factor = 1024 * 1024 * 1024 * 1024
        default: return UInt64(s)
        }
        guard let number = Double(s.dropLast()), number >= 0 else { return nil }
        return UInt64((number * factor).rounded())
    }

    /// 「00:12.73」（分:秒.百分之一秒）、「1:02:03」（时:分:秒）→ 秒。
    public static func parseTime(_ s: String) -> Double? {
        let parts = s.split(separator: ":")
        guard (2...3).contains(parts.count), let last = parts.last, let seconds = Double(last) else { return nil }
        var total = seconds
        var factor = 60.0
        for part in parts.dropLast().reversed() {
            guard let v = Double(part) else { return nil }
            total += v * factor
            factor *= 60
        }
        return total
    }
}

// MARK: - 需要管理员权限的命令

/// POSIX shell 与 AppleScript 字符串转义。
public enum ShellQuoting {
    /// 单引号包裹，内部的单引号写成 '\''。结果在 /bin/sh 中总是一个完整的字面参数。
    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func command(_ argv: [String]) -> String {
        argv.map(quote).joined(separator: " ")
    }

    /// AppleScript 字符串字面量。
    public static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// 以 root 运行的一条命令（若干步骤，前一步成功才执行下一步）。只由固定模板构造，
/// 参数全部经过转义，不拼接用户输入的命令文本。
public struct PrivilegedCommand: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case spindump, sysdiagnose, fan, installFanHelper, removeFanHelper
    }

    public var kind: Kind
    /// 每一步是完整的 argv（第一个元素为可执行文件的绝对路径）。
    public var steps: [[String]]
    /// 结果文件。为空时只看退出码（例如移除助手）。
    public var outputPath: String

    /// 免密码风扇助手的安装位置（root 所有的系统目录）。
    public static let fanHelperInstallPath = "/Library/PrivilegedHelperTools/com.runvitra.fan"

    /// 安装免密码风扇助手：复制随应用打包的 runvitra-fan，属主 root:wheel，权限 4755（setuid）。
    /// 助手只接受风扇命令、只允许管理员账户使用，不常驻。之后调节风扇不再弹出授权对话框。
    public static func installFanHelper(source: String) -> PrivilegedCommand {
        PrivilegedCommand(
            kind: .installFanHelper,
            steps: [
                ["/bin/mkdir", "-p", "/Library/PrivilegedHelperTools"],
                ["/usr/bin/install", "-o", "root", "-g", "wheel", "-m", "4755", source, fanHelperInstallPath],
            ],
            outputPath: fanHelperInstallPath
        )
    }

    /// 移除免密码风扇助手。
    public static func removeFanHelper() -> PrivilegedCommand {
        PrivilegedCommand(kind: .removeFanHelper, steps: [["/bin/rm", "-f", fanHelperInstallPath]], outputPath: "")
    }

    public var shellScript: String {
        steps.map(ShellQuoting.command).joined(separator: " && ")
    }

    /// 交给 osascript 执行：系统会弹出标准的管理员授权对话框。
    public var appleScript: String {
        "do shell script " + ShellQuoting.appleScriptString(shellScript) + " with administrator privileges"
    }

    /// 对进程（或整个系统）取样 `duration` 秒，写入 `output`，再把文件交还给当前用户。
    public static func spindump(pid: Int32?, duration: Int, output: String, ownerUID: UInt32) -> PrivilegedCommand {
        let target = pid.map { String($0) } ?? "-noTarget"
        return PrivilegedCommand(
            kind: .spindump,
            steps: [
                ["/usr/sbin/spindump", target, String(max(1, min(60, duration))), "10", "-o", output],
                ["/usr/sbin/chown", String(ownerUID), output],
            ],
            outputPath: output
        )
    }

    /// 调节风扇：以 root 运行随应用打包的 runvitra-fan。结果（一行 JSON）写到 `output`，
    /// 由 runvitra-fan 自己把文件交还给 `ownerUID`（失败时也写结果，所以不用第二步 chown）。
    public static func fan(helperPath: String, command: FanCommand, output: String, ownerUID: UInt32, language: String? = nil) -> PrivilegedCommand {
        PrivilegedCommand(
            kind: .fan,
            steps: [
                [helperPath] + command.arguments + ["--output", output, "--owner", String(ownerUID)]
                    + (language.map { ["--lang", $0] } ?? []),
            ],
            outputPath: output
        )
    }

    /// 系统诊断：结果为 `<directory>/<archiveName>.tar.gz`，完成后交还给当前用户。
    /// `-u` 不显示界面反馈，`-b` 完成后不自动打开访达窗口（Runvitra 自己显示结果）。
    public static func sysdiagnose(directory: String, archiveName: String, ownerUID: UInt32) -> PrivilegedCommand {
        let output = (directory as NSString).appendingPathComponent(archiveName + ".tar.gz")
        return PrivilegedCommand(
            kind: .sysdiagnose,
            steps: [
                ["/usr/bin/sysdiagnose", "-u", "-b", "-f", directory, "-A", archiveName],
                ["/usr/sbin/chown", String(ownerUID), output],
            ],
            outputPath: output
        )
    }
}

// MARK: - 把 top 的数据合并进进程记录

/// top 只采样一次（`-l 1`）时没有 %CPU：用两次运行之间 TIME 列（累计 CPU 时间）的差值计算。
/// PID 被复用、TIME 变小时不计算。
public struct TopCPUTracker: Sendable {
    private var previous: [Int32: Double] = [:]
    private var previousTime: TimeInterval?

    public init() {}

    public mutating func fill(_ stats: inout [Int32: TopProcessStats], at time: TimeInterval) {
        defer {
            previous = stats.compactMapValues(\.cpuTimeSeconds)
            previousTime = time
        }
        guard let previousTime, time - previousTime >= 0.5 else { return }
        let elapsed = time - previousTime
        for (pid, s) in stats where s.cpuPercent == nil {
            guard let now = s.cpuTimeSeconds, let before = previous[pid], now >= before else { continue }
            stats[pid]?.cpuPercent = (now - before) / elapsed * 100
        }
    }
}

/// TIME 是进程自启动以来的累计量，不能把百分比按界面周期反推为历史用量。
/// 同一份 top 表格被多次消费时保留实时值，但只产生一次增量。仅补 libproc 无权限的记录。
public struct TopTimeDeltas: Sendable {
    private struct Reading: Sendable {
        let nanos: UInt64
        let percent: Double?
    }
    private var previous: [ProcessIdentity: Reading] = [:]
    private var stamp: TimeInterval?

    public init() {}

    public mutating func apply(to records: inout [ProcessRecord], sampleTime: TimeInterval) {
        let elapsed = stamp.map { sampleTime - $0 }
        let fresh = elapsed.map { $0 > 0 } ?? true
        var next: [ProcessIdentity: Reading] = [:]
        if fresh { next.reserveCapacity(previous.count) }
        for i in records.indices where records[i].topFilledFields.contains(.cpuTime) {
            let id = records[i].identity
            guard let seconds = records[i].cpuTimeTotal.value, seconds.isFinite, seconds >= 0,
                  let nanos = UInt64(exactly: (seconds * 1_000_000_000).rounded()) else { continue }
            let old = previous[id]
            var percent = records[i].cpuCorePercent.value
            if fresh {
                if let old, let elapsed, nanos >= old.nanos {
                    let delta = nanos - old.nanos
                    if records[i].cpuDeltaNanos == nil { records[i].cpuDeltaNanos = delta }
                    if percent == nil && elapsed >= 0.5 { percent = Double(delta) / elapsed / 10_000_000 }
                }
                next[id] = Reading(nanos: nanos, percent: percent)
            } else if elapsed == 0 && percent == nil {
                percent = old?.percent
            }
            if records[i].cpuCorePercent.status == .denied, let percent {
                records[i].cpuCorePercent = .value(percent)
                records[i].topFilledFields.insert(.cpu)
            }
        }
        if fresh { previous = next; stamp = sampleTime }
    }
}

public enum TopMerge {
    /// - Parameters:
    ///   - stats: 最近一次 top 采样；nil 表示还没有数据或 top 不可用（见 `status`）。
    ///   - status: stats 为 nil 时的原因（等待首次采样 / 不支持）。
    ///
    /// 被压缩内存、Mach 端口数、能耗分数对所有进程都来自 top。CPU、CPU 时间、内存、线程数
    /// 只在 libproc 无权限读取时用 top 的值补上，并在 `topFilledFields` 里记下来源。
    /// top 的数据比本轮采样最多早一个 top 周期；在那之后才启动的进程显示「等待首次采样」。
    public static func apply(_ stats: [Int32: TopProcessStats]?, status: MeasurementStatus, to records: inout [ProcessRecord],
                             sampledAt: Date? = nil, includePower: Bool = true) {
        for i in records.indices {
            guard let stats else {
                let s: MeasurementStatus = status == .measured ? .unavailable : status
                records[i].activity.compressedMemory = .withoutValue(s)
                records[i].activity.machPorts = .withoutValue(s)
                records[i].activity.powerScore = .withoutValue(s)
                records[i].activity.purgeableMemory = .withoutValue(s)
                continue
            }
            guard let t = stats[records[i].pid], sampledAt.map({ records[i].startDate <= $0 }) ?? true else {
                records[i].activity.compressedMemory = .pending
                records[i].activity.machPorts = .pending
                records[i].activity.powerScore = .pending
                records[i].activity.purgeableMemory = .pending
                continue
            }
            records[i].activity.compressedMemory = t.compressedBytes.map { .value($0) } ?? .unavailable
            records[i].activity.machPorts = t.ports.map { .value($0) } ?? .unavailable
            // 能耗分数只在 top 采样两次时有（打开能耗视图时）；其余时候等下一次两次采样。
            records[i].activity.powerScore = includePower ? (t.power.map { .value($0) } ?? .pending) : .pending
            records[i].activity.purgeableMemory = t.purgeableBytes.map { .value($0) } ?? .unsupported

            if records[i].cpuCorePercent.status == .denied, let v = t.cpuPercent {
                records[i].cpuCorePercent = .value(v)
                records[i].topFilledFields.insert(.cpu)
            }
            if records[i].cpuTimeTotal.status == .denied, let v = t.cpuTimeSeconds {
                records[i].cpuTimeTotal = .value(v)
                records[i].topFilledFields.insert(.cpuTime)
            }
            if records[i].memoryFootprint.status == .denied, let v = t.memoryBytes {
                records[i].memoryFootprint = .value(v)
                records[i].topFilledFields.insert(.memory)
            }
            if records[i].threadCount.status == .denied, let v = t.threads {
                records[i].threadCount = .value(v)
                records[i].topFilledFields.insert(.threads)
            }
        }
    }
}
