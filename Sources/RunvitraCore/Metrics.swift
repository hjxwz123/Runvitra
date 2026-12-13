import Foundation

// MARK: - 计数器差值

/// 单调递增计数器的差值计算。计数器变小视为重置（进程或接口被重建），这一轮不给结果。
public enum CounterDelta {
    public static func delta(previous: UInt64, current: UInt64) -> UInt64? {
        current >= previous ? current - previous : nil
    }

    /// 32 位回绕计数器（例如 Mach 的 CPU tick），按回绕处理而不是重置。
    public static func wrappingDelta32(previous: UInt32, current: UInt32) -> UInt32 {
        current &- previous
    }

    /// 由两次计数和时间间隔算速率（每秒）。间隔非正、计数器重置时返回 nil。
    public static func rate(previous: UInt64, current: UInt64, interval: TimeInterval) -> Double? {
        guard interval > 0, let d = delta(previous: previous, current: current) else { return nil }
        return Double(d) / interval
    }
}

// MARK: - 整机 CPU

/// 一个逻辑核心的累计 tick（来自 host_processor_info，32 位回绕计数）。
public struct CPUTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// 一个核心（或整机）在一个采样间隔内的使用率，0...1。
public struct CPUUsage: Sendable, Equatable {
    public var user: Double
    public var system: Double
    public var nice: Double
    public var idle: Double

    public init(user: Double, system: Double, nice: Double, idle: Double) {
        self.user = user
        self.system = system
        self.nice = nice
        self.idle = idle
    }

    public var busy: Double { min(1, max(0, user + system + nice)) }

    public static let zero = CPUUsage(user: 0, system: 0, nice: 0, idle: 1)
}

public enum CPUUsageCalculator {
    /// 计算单个核心的使用率。两次 tick 完全相同（间隔内没有任何 tick）时返回 nil。
    public static func usage(previous: CPUTicks, current: CPUTicks) -> CPUUsage? {
        let du = Double(CounterDelta.wrappingDelta32(previous: previous.user, current: current.user))
        let ds = Double(CounterDelta.wrappingDelta32(previous: previous.system, current: current.system))
        let di = Double(CounterDelta.wrappingDelta32(previous: previous.idle, current: current.idle))
        let dn = Double(CounterDelta.wrappingDelta32(previous: previous.nice, current: current.nice))
        let total = du + ds + di + dn
        guard total > 0 else { return nil }
        return CPUUsage(user: du / total, system: ds / total, nice: dn / total, idle: di / total)
    }

    /// 计算每个核心和整机的使用率。核心数变化时（极少见）返回 nil，等待下一次采样。
    public static func usage(previous: [CPUTicks], current: [CPUTicks]) -> (overall: CPUUsage, perCore: [CPUUsage])? {
        guard !current.isEmpty, previous.count == current.count else { return nil }
        var perCore: [CPUUsage] = []
        perCore.reserveCapacity(current.count)
        var su = 0.0, ss = 0.0, si = 0.0, sn = 0.0
        for (p, c) in zip(previous, current) {
            let du = Double(CounterDelta.wrappingDelta32(previous: p.user, current: c.user))
            let ds = Double(CounterDelta.wrappingDelta32(previous: p.system, current: c.system))
            let di = Double(CounterDelta.wrappingDelta32(previous: p.idle, current: c.idle))
            let dn = Double(CounterDelta.wrappingDelta32(previous: p.nice, current: c.nice))
            su += du; ss += ds; si += di; sn += dn
            let t = du + ds + di + dn
            perCore.append(t > 0 ? CPUUsage(user: du / t, system: ds / t, nice: dn / t, idle: di / t) : .zero)
        }
        let total = su + ss + si + sn
        guard total > 0 else { return nil }
        return (CPUUsage(user: su / total, system: ss / total, nice: sn / total, idle: si / total), perCore)
    }
}

// MARK: - 逐进程指标

/// 把逐次采样的原始累计值转换成 CPU 百分比、磁盘速率等。
///
/// 以 `ProcessIdentity`（PID + 启动时间）为键保存上一轮的计数，PID 被复用时不会把
/// 两个不同进程的计数拿来做差。
public struct ProcessMetricsEngine: Sendable {
    struct Previous: Sendable {
        var timestamp: TimeInterval
        var cpuNanos: UInt64?
        var diskRead: UInt64?
        var diskWrite: UInt64?
        var idleWakeups: UInt64?
        var energy: UInt64?
        var netIn: UInt64?
        var netOut: UInt64?
        var pktIn: UInt64?
        var pktOut: UInt64?
        var gpuTime: UInt64?
        var netStamp: TimeInterval?
        var gpuStamp: TimeInterval?
        var netInRate: Measured<Double>?
        var netOutRate: Measured<Double>?
        var pktInRate: Measured<Double>?
        var pktOutRate: Measured<Double>?
        var gpuRate: Measured<Double>?
    }

    private var previous: [ProcessIdentity: Previous] = [:]

    public init() {}

    /// 处理一轮采样。
    /// - Parameters:
    ///   - samples: 平台层采到的原始数据。
    ///   - timestamp: 单调时钟秒数（不受系统时间调整影响）。
    ///   - userName: 由 uid 解析用户名。
    public mutating func ingest(
        _ samples: [RawProcessSample],
        timestamp: TimeInterval,
        userName: (UInt32) -> String
    ) -> [ProcessRecord] {
        var next: [ProcessIdentity: Previous] = [:]
        next.reserveCapacity(samples.count)
        var records: [ProcessRecord] = []
        records.reserveCapacity(samples.count)

        for s in samples {
            let prev = previous[s.identity]
            let interval = prev.map { timestamp - $0.timestamp } ?? 0

            var cpuPercent: Measured<Double>
            var cpuDelta: UInt64?
            switch s.cpuTimeNanos {
            case .value(let now):
                if let prev, let before = prev.cpuNanos, interval > 0,
                   let d = CounterDelta.delta(previous: before, current: now) {
                    cpuDelta = d
                    cpuPercent = .value(Double(d) / (interval * 1_000_000_000) * 100)
                } else {
                    cpuPercent = .pending
                }
            default:
                cpuPercent = .withoutValue(s.cpuTimeNanos.status)
            }

            let (readRate, readDelta) = Self.rate(current: s.diskReadBytes, previous: prev?.diskRead, interval: interval)
            let (writeRate, writeDelta) = Self.rate(current: s.diskWrittenBytes, previous: prev?.diskWrite, interval: interval)

            let x = s.extras
            let (wakeRate, _) = Self.rate(current: x.idleWakeups, previous: prev?.idleWakeups, interval: interval)
            let (energyRate, energyDelta) = Self.rate(current: x.energyNanojoules, previous: prev?.energy, interval: interval)
            // 网络和 GPU 的读数不是每轮都更新：同一份读数沿用上一次的速率，有新读数时按两次读数的真实间隔计算。
            // nettop 临时失败时只保留该进程上次成功的计数和来源时刻；本轮仍显示读取失败。
            // 暂停更新会 reset，暂停历史由 HistoryWindow 单独划定边界，不在这里跨身份补差。
            let netFailed = x.networkBytesIn.status == .unavailable && x.networkBytesOut.status == .unavailable
            let netStamp = x.networkSampleTime ?? timestamp
            let netHeld = !netFailed && x.networkSampleTime != nil && netStamp == prev?.netStamp
            let netInterval = Self.sourceInterval(netStamp, prev?.netStamp, fallback: interval)
            let (netInRate, netInDelta) = netHeld ? (prev?.netInRate ?? .pending, nil)
                : Self.rate(current: x.networkBytesIn, previous: prev?.netIn, interval: netInterval)
            let (netOutRate, netOutDelta) = netHeld ? (prev?.netOutRate ?? .pending, nil)
                : Self.rate(current: x.networkBytesOut, previous: prev?.netOut, interval: netInterval)
            let pktInRate = netHeld ? (prev?.pktInRate ?? .pending)
                : Self.rate(current: x.networkPacketsIn, previous: prev?.pktIn, interval: netInterval).0
            let pktOutRate = netHeld ? (prev?.pktOutRate ?? .pending)
                : Self.rate(current: x.networkPacketsOut, previous: prev?.pktOut, interval: netInterval).0
            let gpuHeld = x.gpuSampleTime != nil && x.gpuSampleTime == prev?.gpuStamp
            let gpuRate = gpuHeld ? (prev?.gpuRate ?? .pending)
                : Self.rate(current: x.gpuTimeNanos, previous: prev?.gpuTime,
                            interval: Self.sourceInterval(x.gpuSampleTime, prev?.gpuStamp, fallback: interval)).0
            var networkDelta: UInt64?
            if netInDelta != nil || netOutDelta != nil {
                networkDelta = (netInDelta ?? 0) &+ (netOutDelta ?? 0)
            }

            let activity = ProcessActivity(
                processGroupID: x.processGroupID,
                idleWakeupsRate: wakeRate,
                idleWakeupsTotal: x.idleWakeups,
                interruptWakeupsTotal: x.interruptWakeups,
                // 纳焦/秒 = 纳瓦；÷ 1e6 得到毫瓦。
                cpuPowerMilliwatts: energyRate.map { $0 / 1_000_000 },
                energyTotalJoules: x.energyNanojoules.map { Double($0) / 1_000_000_000 },
                peakFootprint: x.peakFootprint,
                virtualSize: x.virtualSize,
                runningThreads: x.runningThreads,
                contextSwitches: x.contextSwitches,
                faults: x.faults,
                pageins: x.pageins,
                machMessagesSent: x.machMessagesSent,
                machMessagesReceived: x.machMessagesReceived,
                machSyscalls: x.machSyscalls,
                unixSyscalls: x.unixSyscalls,
                networkReceiveRate: netInRate,
                networkSendRate: netOutRate,
                networkReceivedTotal: x.networkBytesIn,
                networkSentTotal: x.networkBytesOut,
                networkPacketsInRate: pktInRate,
                networkPacketsOutRate: pktOutRate,
                networkPacketsInTotal: x.networkPacketsIn,
                networkPacketsOutTotal: x.networkPacketsOut,
                // 纳秒/秒 ÷ 1e9 × 100 = 百分比。
                gpuPercent: gpuRate.map { min(100, $0 / 10_000_000) },
                gpuTimeTotal: x.gpuTimeNanos.map { TimeInterval($0) / 1_000_000_000 },
                sleepAssertions: x.sleepAssertions,
                hasWindows: x.hasWindows,
                sandboxed: x.sandboxed,
                ports: x.ports
            )

            next[s.identity] = Previous(
                timestamp: timestamp,
                cpuNanos: s.cpuTimeNanos.value,
                diskRead: s.diskReadBytes.value,
                diskWrite: s.diskWrittenBytes.value,
                idleWakeups: x.idleWakeups.value,
                energy: x.energyNanojoules.value,
                netIn: netFailed ? prev?.netIn : x.networkBytesIn.value,
                netOut: netFailed ? prev?.netOut : x.networkBytesOut.value,
                pktIn: netFailed ? prev?.pktIn : x.networkPacketsIn.value,
                pktOut: netFailed ? prev?.pktOut : x.networkPacketsOut.value,
                gpuTime: x.gpuTimeNanos.value,
                netStamp: netFailed ? prev?.netStamp : netStamp,
                gpuStamp: x.gpuSampleTime,
                netInRate: netInRate,
                netOutRate: netOutRate,
                pktInRate: pktInRate,
                pktOutRate: pktOutRate,
                gpuRate: gpuRate
            )

            records.append(ProcessRecord(
                identity: s.identity,
                parentPID: s.parentPID,
                uid: s.uid,
                userName: userName(s.uid),
                name: s.name,
                executablePath: s.executablePath,
                architecture: s.architecture,
                runState: s.runState,
                nice: s.nice,
                cpuCorePercent: cpuPercent,
                cpuTimeTotal: s.cpuTimeNanos.map { TimeInterval($0) / 1_000_000_000 },
                memoryFootprint: s.memoryFootprint,
                residentMemory: s.residentMemory,
                diskReadRate: readRate,
                diskWriteRate: writeRate,
                diskReadTotal: s.diskReadBytes,
                diskWriteTotal: s.diskWrittenBytes,
                threadCount: s.threadCount,
                activity: activity,
                cpuDeltaNanos: cpuDelta,
                diskReadDelta: readDelta,
                diskWriteDelta: writeDelta,
                networkDelta: networkDelta,
                energyDeltaNanojoules: energyDelta
            ))
        }
        previous = next
        return records
    }

    /// 清空历史，下一轮所有速率重新进入「等待采样」。
    public mutating func reset() {
        previous.removeAll()
    }

    /// 有读取时刻时用两次读取之间的间隔，否则用两轮采样之间的间隔。
    static func sourceInterval(_ stamp: TimeInterval?, _ previous: TimeInterval?, fallback: TimeInterval) -> TimeInterval {
        guard let stamp, let previous, stamp > previous else { return fallback }
        return stamp - previous
    }

    static func rate(current: Measured<UInt64>, previous: UInt64?, interval: TimeInterval) -> (Measured<Double>, UInt64?) {
        switch current {
        case .value(let now):
            guard let previous, interval > 0, let d = CounterDelta.delta(previous: previous, current: now) else {
                return (.pending, nil)
            }
            return (.value(Double(d) / interval), d)
        default:
            return (.withoutValue(current.status), nil)
        }
    }
}

// MARK: - 计数器组速率（磁盘、网络接口）

/// 一组带名字的累计计数器（例如每块磁盘的读写字节、每个网卡的收发字节）的速率计算。
public struct CounterSetRateTracker<Key: Hashable> {
    private var previous: [Key: UInt64] = [:]
    private var previousTimestamp: TimeInterval?

    public init() {}

    /// 返回每个键的速率；第一次出现的键、或计数器重置的键为 `.pending`。
    public mutating func update(_ counters: [Key: UInt64], timestamp: TimeInterval) -> [Key: Measured<Double>] {
        var result: [Key: Measured<Double>] = [:]
        let interval = previousTimestamp.map { timestamp - $0 } ?? 0
        for (key, value) in counters {
            if let before = previous[key], let r = CounterDelta.rate(previous: before, current: value, interval: interval) {
                result[key] = .value(r)
            } else {
                result[key] = .pending
            }
        }
        previous = counters
        previousTimestamp = timestamp
        return result
    }
}
