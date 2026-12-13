import Foundation

/// 精确的最近一小时索引。正式小时桶仍保存全部数据；这里最多保留 61 个分钟块。
/// 完整分钟用预先合计的数值，只有跨越查询边界的分钟才重新读取各次采样。
struct RecentHour: Codable, Equatable, Sendable {
    var legacy: [HistoryBucket] = []
    private var minutes: [Minute] = []

    init(legacy: [HistoryBucket] = []) { self.legacy = legacy }

    mutating func expire(at date: Date) {
        let cutoff = date.addingTimeInterval(-3600)
        minutes.removeAll { $0.last <= cutoff }
        legacy.removeAll { $0.end <= cutoff }
    }

    mutating func append(_ deltas: [HistoryDelta], at date: Date, interval: TimeInterval) {
        let minute = floor(date.timeIntervalSinceReferenceDate / 60)
        if minutes.last?.minute != minute {
            expire(at: date)
            if let i = minutes.firstIndex(where: { $0.minute == minute }) {
                minutes.swapAt(i, minutes.count - 1)
            } else {
                minutes.append(Minute(minute: minute))
            }
        }
        minutes[minutes.count - 1].append(deltas, at: date, interval: interval)
    }

    func usage(at now: Date) -> [String: HistoryUsage] {
        let from = now.addingTimeInterval(-3600)
        var result: [String: HistoryUsage] = [:]
        result.reserveCapacity(minutes.last?.slots.count ?? 0)
        for block in minutes where block.last > from && block.first <= now {
            let totals = block.first > from && block.last <= now ? block.totals : block.sum(from: from, to: now).totals
            for (key, slot) in block.slots where totals.indices.contains(slot) && totals[slot].observedSeconds >= 0 {
                result[key, default: HistoryUsage()].merge(totals[slot])
            }
        }
        // 升级前只存了整小时的合计。不能从一个跨边界的旧桶猜出其中几分钟的用量。
        for bucket in legacy where bucket.start >= from && bucket.start <= now {
            for (key, value) in bucket.usage { result[key, default: HistoryUsage()].merge(value) }
        }
        return result
    }

    // 条目头低 4 位是磁盘可用性，再用 8 位描述非零/可选字段，其余位是非连续槽编号。
    private enum Flag {
        static let cpu: UInt64 = 16, zeroEnergy: UInt64 = 32, write: UInt64 = 64, memory: UInt64 = 128
        static let network: UInt64 = 256, energy: UInt64 = 512, duration: UInt64 = 1024, read: UInt64 = 2048
    }

    private struct Minute: Equatable, Sendable {
        let minute: Double
        var first = Date.distantFuture
        var last = Date.distantPast
        var slots: [String: Int] = [:]
        var totals: [HistoryUsage] = []
        // 每个键只保存一次路径；每轮共用时刻、时长。零计数只占一个标志位。
        private var bytes: [UInt8] = []
        private var peaks: [UInt64] = []

        init(minute: Double) { self.minute = minute }

        mutating func append(_ deltas: [HistoryDelta], at date: Date, interval: TimeInterval) {
            first = min(first, date)
            last = max(last, date)
            bytes.put(date.timeIntervalSinceReferenceDate.bitPattern)
            bytes.put(interval.bitPattern)
            bytes.put(UInt64(deltas.count))
            var nextSlot = 0
            for d in deltas {
                let slot: Int
                if let i = slots[d.key] { slot = i } else {
                    slot = totals.count
                    slots[d.key] = slot
                    totals.append(HistoryUsage())
                    peaks.append(0)
                }
                let u = d.usage
                totals[slot].merge(u)
                var flags = UInt64(u.diskFlags)
                if u.cpuNanos != 0 { flags |= Flag.cpu }
                if u.diskReadBytes != 0 { flags |= Flag.read }
                if u.diskWriteBytes != 0 { flags |= Flag.write }
                if u.peakMemoryBytes != peaks[slot] { flags |= Flag.memory }
                if u.networkBytes != nil { flags |= Flag.network }
                if let energy = u.energyNanojoules { flags |= energy == 0 ? Flag.zeroEnergy : Flag.energy }
                if u.observedSeconds != interval { flags |= Flag.duration }
                // 相邻条目通常顺序相同，连续槽省略编号；乱序、退出、新增均可显式定位。
                let code = slot == nextSlot ? 0 : UInt64(slot + 1)
                bytes.put(code << 12 | flags)
                nextSlot = slot + 1
                if u.cpuNanos != 0 { bytes.put(u.cpuNanos) }
                if u.diskReadBytes != 0 { bytes.put(u.diskReadBytes) }
                if u.diskWriteBytes != 0 { bytes.put(u.diskWriteBytes) }
                if u.peakMemoryBytes != peaks[slot] { bytes.put(u.peakMemoryBytes); peaks[slot] = u.peakMemoryBytes }
                if let n = u.networkBytes { bytes.put(n) }
                if let n = u.energyNanojoules, n != 0 { bytes.put(n) }
                if u.observedSeconds != interval { bytes.put(u.observedSeconds.bitPattern) }
            }
        }

        func sum(from: Date, to: Date) -> (totals: [HistoryUsage], peaks: [UInt64]) {
            // -1 是边界分钟中尚未出现的键，仅用于临时汇总，不写入磁盘。
            var result = Array(repeating: HistoryUsage(observedSeconds: -1), count: slots.count)
            var previous = Array(repeating: UInt64(0), count: slots.count)
            var index = 0
            while index < bytes.count {
                guard let t = bytes.take(&index), let dt = bytes.take(&index), let count = bytes.take(&index),
                      count <= bytes.count - index else { return ([], []) }
                let date = Date(timeIntervalSinceReferenceDate: Double(bitPattern: t))
                let include = date > from && date <= to
                var nextSlot = 0
                for _ in 0..<count {
                    guard let tag = bytes.take(&index) else { return ([], []) }
                    let code = Int(tag >> 12)
                    let i = code == 0 ? nextSlot : code - 1
                    nextSlot = i + 1
                    guard result.indices.contains(i) else { return ([], []) }
                    var u = HistoryUsage()
                    u.diskFlags = UInt8(tag & 15)
                    if tag & Flag.cpu != 0 { guard let n = bytes.take(&index) else { return ([], []) }; u.cpuNanos = n }
                    if tag & Flag.zeroEnergy != 0 { u.energyNanojoules = 0 }
                    if tag & Flag.read != 0 { guard let n = bytes.take(&index) else { return ([], []) }; u.diskReadBytes = n }
                    if tag & Flag.write != 0 { guard let n = bytes.take(&index) else { return ([], []) }; u.diskWriteBytes = n }
                    if tag & Flag.memory != 0 { guard let n = bytes.take(&index) else { return ([], []) }; previous[i] = n }
                    u.peakMemoryBytes = previous[i]
                    if tag & Flag.network != 0 { guard let n = bytes.take(&index) else { return ([], []) }; u.networkBytes = n }
                    if tag & Flag.energy != 0 { guard let n = bytes.take(&index) else { return ([], []) }; u.energyNanojoules = n }
                    if tag & Flag.duration != 0 {
                        guard let n = bytes.take(&index) else { return ([], []) }
                        u.observedSeconds = Double(bitPattern: n)
                    } else { u.observedSeconds = Double(bitPattern: dt) }
                    if include {
                        if result[i].observedSeconds < 0 { result[i] = u } else { result[i].merge(u) }
                    }
                }
            }
            return (result, previous)
        }

        init(_ block: Block, keys: [String]) throws {
            minute = block.minute
            first = block.first
            last = block.last
            var cursor = 0
            let ids = Array(block.ids)
            while cursor < ids.count {
                guard let id = ids.take(&cursor), id < keys.count, slots[keys[Int(id)]] == nil else {
                    throw ArchiveError.invalidIndex
                }
                slots[keys[Int(id)]] = slots.count
            }
            bytes = Array(block.data)
            (totals, peaks) = sum(from: .distantPast, to: .distantFuture)
            guard totals.count == slots.count,
                  totals.allSatisfy({ $0.observedSeconds.isFinite && $0.observedSeconds >= 0 }) else {
                throw ArchiveError.invalidIndex
            }
        }

        func block(pool: inout [String: Int]) -> Block {
            var ordered = Array(repeating: 0, count: slots.count)
            for (key, slot) in slots {
                if let id = pool[key] { ordered[slot] = id }
                else { ordered[slot] = pool.count; pool[key] = pool.count }
            }
            var ids: [UInt8] = []
            ids.reserveCapacity(ordered.count * 2)
            for id in ordered { ids.put(UInt64(id)) }
            return Block(minute: minute, first: first, last: last, ids: Data(ids), data: Data(bytes))
        }
    }

    // 保存时整小时共用一个路径表，避免长路径在 61 个分钟块中重复写入。
    private enum ArchiveError: Error { case invalidIndex }
    private struct Block: Codable {
        let minute: Double
        let first, last: Date
        let ids, data: Data
    }
    private enum CodingKeys: CodingKey { case legacy, keys, minutes }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(legacy, forKey: .legacy)
        var pool: [String: Int] = [:]
        var blocks = c.nestedUnkeyedContainer(forKey: .minutes)
        for minute in minutes { try blocks.encode(minute.block(pool: &pool)) }
        var keys = Array(repeating: "", count: pool.count)
        for (key, i) in pool { keys[i] = key }
        try c.encode(keys, forKey: .keys)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        legacy = try c.decode([HistoryBucket].self, forKey: .legacy)
        let keys = try c.decode([String].self, forKey: .keys)
        var blocks = try c.nestedUnkeyedContainer(forKey: .minutes)
        while !blocks.isAtEnd {
            minutes.append(try Minute(blocks.decode(Block.self), keys: keys))
        }
    }
}

private extension Array where Element == UInt8 {
    mutating func put(_ value: UInt64) {
        var n = value
        while n >= 128 { append(UInt8(truncatingIfNeeded: n) | 128); n >>= 7 }
        append(UInt8(n))
    }

    func take(_ index: inout Int) -> UInt64? {
        var n: UInt64 = 0, shift = 0
        while index < count && shift < 64 {
            let b = self[index]
            guard shift != 63 || b <= 1 else { return nil }
            index += 1
            n |= UInt64(b & 127) << shift
            if b < 128 { return n }
            shift += 7
        }
        return nil
    }
}
