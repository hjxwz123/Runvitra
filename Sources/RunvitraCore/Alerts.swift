import Foundation

/// 「持续超过阈值」检测：数值连续高于阈值达到指定时长才触发一次；触发后进入冷却，
/// 冷却结束且仍然超标时才会再次触发。数值回落到阈值以下后计时清零。
public struct SustainedThresholdDetector<Key: Hashable> {
    public var threshold: Double
    public var duration: TimeInterval
    public var cooldown: TimeInterval

    private var aboveSince: [Key: Date] = [:]
    private var lastFired: [Key: Date] = [:]

    public init(threshold: Double, duration: TimeInterval, cooldown: TimeInterval) {
        self.threshold = threshold
        self.duration = duration
        self.cooldown = cooldown
    }

    public struct Event: Equatable {
        public var key: Key
        public var value: Double
        public var since: Date
    }

    /// 输入本轮所有键的当前值。没有出现在本轮的键视为已消失，计时清零。
    public mutating func update(_ values: [Key: Double], at now: Date) -> [Event] {
        var events: [Event] = []
        var nextAbove: [Key: Date] = [:]
        for (key, value) in values {
            guard value > threshold else { continue }
            let since = aboveSince[key] ?? now
            nextAbove[key] = since
            guard now.timeIntervalSince(since) >= duration else { continue }
            if let fired = lastFired[key], now.timeIntervalSince(fired) < cooldown { continue }
            lastFired[key] = now
            events.append(Event(key: key, value: value, since: since))
        }
        aboveSince = nextAbove
        // 清理早已过冷却期且不再超标的记录。
        lastFired = lastFired.filter { nextAbove[$0.key] != nil || now.timeIntervalSince($0.value) < cooldown }
        return events
    }

    public mutating func reset() {
        aboveSince.removeAll()
        lastFired.removeAll()
    }
}

/// 提醒规则设置。
public struct AlertSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// 单个进程（或应用组）CPU 阈值，单位与界面的 CPU 百分比模式一致。
    public var processCPUPercent: Double
    /// 单个进程（或应用组）内存阈值，字节。
    public var processMemoryBytes: UInt64
    /// 整机 CPU 阈值，0...100。
    public var systemCPUPercent: Double
    /// 整机内存已用比例阈值，0...100。
    public var systemMemoryPercent: Double
    /// 需要持续的秒数。
    public var sustainSeconds: Double
    /// 同一对象再次提醒的最短间隔。
    public var cooldownSeconds: Double

    public init(enabled: Bool = false, processCPUPercent: Double = 80, processMemoryBytes: UInt64 = 4 * 1_073_741_824, systemCPUPercent: Double = 90, systemMemoryPercent: Double = 90, sustainSeconds: Double = 60, cooldownSeconds: Double = 900) {
        self.enabled = enabled
        self.processCPUPercent = processCPUPercent
        self.processMemoryBytes = processMemoryBytes
        self.systemCPUPercent = systemCPUPercent
        self.systemMemoryPercent = systemMemoryPercent
        self.sustainSeconds = sustainSeconds
        self.cooldownSeconds = cooldownSeconds
    }
}
