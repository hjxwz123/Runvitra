import Foundation

/// 固定容量的环形缓冲，性能图使用（默认保留最近 60 个点）。
public struct TimeSeries<Element>: Sendable where Element: Sendable {
    public let capacity: Int
    private var storage: [Element] = []
    private var head = 0

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    public mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[head] = element
            head = (head + 1) % capacity
        }
    }

    public mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
    }

    /// 从旧到新。
    public var values: [Element] {
        if storage.count < capacity || head == 0 { return storage }
        var chronological: [Element] = []
        chronological.reserveCapacity(storage.count)
        chronological.append(contentsOf: storage[head...])
        chronological.append(contentsOf: storage[..<head])
        return chronological
    }

    public var count: Int { storage.count }
    public var isEmpty: Bool { storage.isEmpty }

    public var latest: Element? {
        guard !storage.isEmpty else { return nil }
        if storage.count < capacity { return storage.last }
        return storage[(head - 1 + capacity) % capacity]
    }
}

/// 同一轮发布的各条曲线共用一条时间轴。时间来自采样源，而非 UI 回调或当前刷新档位。
public struct SampleTimeline: Sendable {
    private var times: TimeSeries<TimeInterval>
    public let gapLimit: TimeInterval

    public init(capacity: Int, gapLimit: TimeInterval = 12) {
        times = TimeSeries(capacity: capacity)
        self.gapLimit = gapLimit
    }

    public mutating func append(_ timestamp: TimeInterval) { times.append(timestamp) }
    public mutating func removeAll() { times.removeAll() }

    /// values 可能在清除 CPU 历史、插入新设备后更短，按末端对齐。
    public func axis(limit: Int? = nil) -> Axis {
        let values = times.values
        let ticks = values.suffix(limit ?? values.count)
        let end = ticks.last ?? 0
        return Axis(ages: ticks.map { end - $0 }, gapLimit: gapLimit)
    }

    public struct Axis: Sendable {
        public let ages: [TimeInterval]
        let gapLimit: TimeInterval
        public var span: TimeInterval { ages.first ?? 0 }
        public func breaksBefore(_ index: Int) -> Bool {
            index > 0 && ages[index - 1] - ages[index] > gapLimit
        }
    }
}

extension TimeSeries where Element == Double {
    public var maximum: Double { storage.max() ?? 0 }
}

extension TimeSeries where Element == Double? {
    /// 忽略缺失点的最大值。
    public var maximum: Double { storage.lazy.compactMap { $0 }.max() ?? 0 }
}
