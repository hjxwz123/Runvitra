import XCTest
@testable import RunvitraCore

final class MeasuredTests: XCTestCase {
    func testZeroIsAValueNotAStatus() {
        let m: Measured<Double> = .value(0)
        XCTAssertEqual(m.value, 0)
        XCTAssertEqual(m.status, .measured)
        XCTAssertNotEqual(m, .pending)
        XCTAssertEqual(Format.measured(m) { Format.percent($0) }, "0.0%")
    }

    func testStatusLabelsAreDistinct() {
        let labels = [MeasurementStatus.pending, .denied, .unsupported, .unavailable].map(\.shortLabel)
        XCTAssertEqual(Set(labels).count, 4)
        XCTAssertEqual(Format.measured(Measured<Double>.denied) { "\($0)" }, "无权限")
        XCTAssertEqual(Format.measured(Measured<Double>.pending) { "\($0)" }, "等待采样")
        XCTAssertEqual(Format.measured(Measured<Double>.unsupported) { "\($0)" }, "不支持")
    }

    func testSumCountsMissingMembers() {
        let s = MeasuredSum<Double>.sum([.value(10), .denied, .value(5), .pending])
        XCTAssertEqual(s.total, .value(15))
        XCTAssertEqual(s.missingCount, 2)
        XCTAssertTrue(s.isPartial)
    }

    func testSumWithoutValuesKeepsMostInformativeStatus() {
        XCTAssertEqual(MeasuredSum<Double>.sum([.denied, .pending]).total, .pending)
        XCTAssertEqual(MeasuredSum<Double>.sum([.unsupported, .denied]).total, .denied)
        XCTAssertEqual(MeasuredSum<Double>.sum([]).total, .unavailable)
    }

    func testOrderingPutsValuesFirstInBothDirections() {
        let values: [Measured<Double>] = [.denied, .value(1), .pending, .value(3), .unsupported]
        let desc = values.sorted { MeasuredOrdering.compare($0, $1, ascending: false) == .orderedAscending }
        XCTAssertEqual(desc, [.value(3), .value(1), .pending, .denied, .unsupported])
        let asc = values.sorted { MeasuredOrdering.compare($0, $1, ascending: true) == .orderedAscending }
        XCTAssertEqual(asc, [.value(1), .value(3), .pending, .denied, .unsupported])
    }
}

final class CounterTests: XCTestCase {
    func testResetCounterYieldsNil() {
        XCTAssertNil(CounterDelta.delta(previous: 100, current: 50))
        XCTAssertEqual(CounterDelta.delta(previous: 50, current: 100), 50)
        XCTAssertNil(CounterDelta.rate(previous: 0, current: 10, interval: 0))
        XCTAssertEqual(CounterDelta.rate(previous: 0, current: 10, interval: 2), 5)
    }

    func testWrapping32() {
        XCTAssertEqual(CounterDelta.wrappingDelta32(previous: UInt32.max - 1, current: 3), 5)
    }

    func testCounterSetTracker() {
        var t = CounterSetRateTracker<String>()
        let first = t.update(["en0": 1000], timestamp: 10)
        XCTAssertEqual(first["en0"], .pending)
        let second = t.update(["en0": 3000, "en1": 5], timestamp: 12)
        XCTAssertEqual(second["en0"], .value(1000))
        XCTAssertEqual(second["en1"], .pending)
        let reset = t.update(["en0": 10, "en1": 25], timestamp: 13)
        XCTAssertEqual(reset["en0"], .pending, "counter went backwards: treat as reset")
        XCTAssertEqual(reset["en1"], .value(20))
    }
}

final class CPUUsageTests: XCTestCase {
    func testSingleCore() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 150, system: 75, idle: 1025, nice: 0)
        let u = CPUUsageCalculator.usage(previous: a, current: b)!
        XCTAssertEqual(u.user, 0.2, accuracy: 1e-9)
        XCTAssertEqual(u.system, 0.1, accuracy: 1e-9)
        XCTAssertEqual(u.busy, 0.3, accuracy: 1e-9)
    }

    func testNoTicksYieldsNil() {
        let a = CPUTicks(user: 1, system: 1, idle: 1, nice: 1)
        XCTAssertNil(CPUUsageCalculator.usage(previous: a, current: a))
    }

    func testOverallIsTickWeighted() {
        let prev = [CPUTicks(user: 0, system: 0, idle: 0, nice: 0), CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let cur = [CPUTicks(user: 100, system: 0, idle: 0, nice: 0), CPUTicks(user: 0, system: 0, idle: 100, nice: 0)]
        let r = CPUUsageCalculator.usage(previous: prev, current: cur)!
        XCTAssertEqual(r.overall.busy, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r.perCore.map(\.busy), [1, 0])
    }

    func testCoreCountChangeWaits() {
        let prev = [CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let cur = [CPUTicks(user: 1, system: 0, idle: 0, nice: 0), CPUTicks(user: 1, system: 0, idle: 0, nice: 0)]
        XCTAssertNil(CPUUsageCalculator.usage(previous: prev, current: cur))
    }

    func testWrapAroundTicks() {
        let a = CPUTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)
        let b = CPUTicks(user: 10, system: 0, idle: 20, nice: 0)
        let u = CPUUsageCalculator.usage(previous: a, current: b)!
        XCTAssertEqual(u.user, 20.0 / 40.0, accuracy: 1e-9)
    }
}

final class ProcessMetricsEngineTests: XCTestCase {
    func testFirstSampleIsPendingThenComputesRates() {
        var engine = ProcessMetricsEngine()
        let first = engine.ingest([Fixtures.raw(pid: 10, cpu: .value(1_000_000_000), read: .value(0))], timestamp: 100) { _ in "alice" }
        XCTAssertEqual(first[0].cpuCorePercent, .pending)
        XCTAssertEqual(first[0].diskReadRate, .pending)
        XCTAssertEqual(first[0].memoryFootprint, .value(1024), "memory is available immediately")
        XCTAssertEqual(first[0].userName, "alice")

        // 2 秒内用了 1 秒 CPU = 单核 50%。
        let second = engine.ingest([Fixtures.raw(pid: 10, cpu: .value(2_000_000_000), read: .value(4096))], timestamp: 102) { _ in "alice" }
        guard case .value(let cpu) = second[0].cpuCorePercent else { return XCTFail("expected value") }
        XCTAssertEqual(cpu, 50, accuracy: 1e-9)
        XCTAssertEqual(second[0].diskReadRate, .value(2048))
        XCTAssertEqual(second[0].cpuDeltaNanos, 1_000_000_000)
        XCTAssertEqual(second[0].diskReadDelta, 4096)
    }

    func testIdleProcessReportsRealZero() {
        var engine = ProcessMetricsEngine()
        _ = engine.ingest([Fixtures.raw(pid: 10, cpu: .value(5))], timestamp: 0) { _ in "" }
        let r = engine.ingest([Fixtures.raw(pid: 10, cpu: .value(5))], timestamp: 1) { _ in "" }
        XCTAssertEqual(r[0].cpuCorePercent, .value(0))
    }

    func testPIDReuseDoesNotMixCounters() {
        var engine = ProcessMetricsEngine()
        _ = engine.ingest([Fixtures.raw(pid: 10, start: 1, cpu: .value(9_000_000_000))], timestamp: 0) { _ in "" }
        // 同一 PID，启动时间不同：是另一个进程。
        let r = engine.ingest([Fixtures.raw(pid: 10, start: 2, cpu: .value(1_000))], timestamp: 1) { _ in "" }
        XCTAssertEqual(r[0].cpuCorePercent, .pending)
    }

    func testDeniedStaysDenied() {
        var engine = ProcessMetricsEngine()
        _ = engine.ingest([Fixtures.raw(pid: 1, uid: 0, cpu: .denied, memory: .denied, read: .denied, write: .denied, threads: .denied)], timestamp: 0) { _ in "root" }
        let r = engine.ingest([Fixtures.raw(pid: 1, uid: 0, cpu: .denied, memory: .denied, read: .denied, write: .denied, threads: .denied)], timestamp: 1) { _ in "root" }
        XCTAssertEqual(r[0].cpuCorePercent, .denied)
        XCTAssertEqual(r[0].diskReadRate, .denied)
        XCTAssertEqual(r[0].memoryFootprint, .denied)
        XCTAssertTrue(r[0].hasDeniedMetrics)
    }

    func testNetworkAndGPUPerProcessAreUnsupported() {
        let r = Fixtures.record(pid: 5)
        XCTAssertEqual(r.networkRate, .unsupported)
        XCTAssertEqual(r.gpuPercent, .unsupported)
    }

    func testCPUModeConversion() {
        XCTAssertEqual(CPUPercentMode.totalCapacity.convert(corePercent: 200, logicalCores: 8), 25)
        XCTAssertEqual(CPUPercentMode.perCore.convert(corePercent: 200, logicalCores: 8), 200)
        XCTAssertEqual(CPUPercentMode.totalCapacity.convert(corePercent: 50, logicalCores: 0), 50)
    }
}

final class SystemMetricsEngineTests: XCTestCase {
    func sample(ticks: [CPUTicks], diskRead: UInt64, rx: UInt64, configured: Bool = true) -> SystemRawSample {
        SystemRawSample(
            cpuTicks: ticks,
            memory: .pending,
            disks: [DiskDeviceCounters(id: "disk0", name: "SSD", bytesRead: diskRead, bytesWritten: 0, operationsRead: diskRead / 4096, operationsWritten: 0, readTimeNanos: diskRead, writeTimeNanos: 0)],
            interfaces: [
                NetworkInterfaceCounters(bsdName: "en0", displayName: "Wi-Fi", kind: .wifi, bytesIn: rx, bytesOut: 0, packetsIn: 0, packetsOut: 0, linkSpeedBitsPerSecond: nil, isUp: true, isConfigured: configured, addresses: []),
                NetworkInterfaceCounters(bsdName: "utun3", displayName: nil, kind: .vpn, bytesIn: rx, bytesOut: 0, packetsIn: 0, packetsOut: 0, linkSpeedBitsPerSecond: nil, isUp: true, isConfigured: true, addresses: []),
            ],
            gpus: [],
            loadAverage: nil,
            bootDate: nil
        )
    }

    func testRatesAndPendingFirst() {
        var engine = SystemMetricsEngine()
        let t0 = [CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let t1 = [CPUTicks(user: 25, system: 25, idle: 50, nice: 0)]
        let first = engine.ingest(sample(ticks: t0, diskRead: 0, rx: 0), timestamp: 0)
        XCTAssertEqual(first.cpu.status, .pending)
        XCTAssertEqual(first.disks[0].readRate, .pending)
        XCTAssertEqual(first.totalReceiveRate, .pending)

        let second = engine.ingest(sample(ticks: t1, diskRead: 8192, rx: 1000), timestamp: 2)
        XCTAssertEqual(second.cpu.value?.busy ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(second.disks[0].readRate, .value(4096))
        XCTAssertEqual(second.disks[0].readOpsRate, .value(1))
        XCTAssertEqual(second.totalDiskReadRate, .value(4096))
        // VPN 隧道不计入整机合计，避免重复计算。
        XCTAssertEqual(second.totalReceiveRate, .value(500))
    }

    func testLatencyWithNoIOIsZero() {
        var engine = SystemMetricsEngine()
        let t = [CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        _ = engine.ingest(sample(ticks: t, diskRead: 4096, rx: 0), timestamp: 0)
        let r = engine.ingest(sample(ticks: t, diskRead: 4096, rx: 0), timestamp: 1)
        XCTAssertEqual(r.disks[0].averageLatency, .value(0))
    }

    func testMemoryFromPages() {
        let m = MemoryStats.fromPageCounts(
            totalBytes: 16 * 1024 * 16384, pageSize: 16384,
            freePages: 4, speculativePages: 1, wiredPages: 2, compressorPages: 1, purgeablePages: 1, externalPages: 3, internalPages: 6,
            swapTotal: .value(0), swapUsed: .value(0), pressure: .value(.normal))
        XCTAssertEqual(m.appBytes, 5 * 16384)
        XCTAssertEqual(m.usedBytes, (5 + 2 + 1) * 16384)
        XCTAssertEqual(m.cachedFilesBytes, 4 * 16384)
        XCTAssertEqual(m.freeBytes, 3 * 16384)
        XCTAssertEqual(m.availableBytes, m.totalBytes - m.usedBytes)
        XCTAssertEqual(m.usedFraction, 8.0 / (16 * 1024), accuracy: 1e-12)
    }
}

final class TimeSeriesTests: XCTestCase {
    func testTimelineUsesActualTimesAcrossSpeedChangesAndPause() {
        var timeline = SampleTimeline(capacity: 5)
        for t in [10.0, 12, 14, 14.5, 14.7] { timeline.append(t) }
        let axis = timeline.axis()
        XCTAssertEqual(axis.span, 4.7, accuracy: 0.0001)
        XCTAssertEqual(axis.ages[2], 0.7, accuracy: 0.0001)
        XCTAssertEqual(timeline.axis(limit: 2).span, 0.2, accuracy: 0.0001)
        timeline.append(80)
        XCTAssertEqual(timeline.axis().span, 68)
        XCTAssertTrue(timeline.axis().breaksBefore(4))
        XCTAssertFalse(timeline.axis().breaksBefore(2))
        timeline.removeAll()
        XCTAssertTrue(timeline.axis().ages.isEmpty)
    }

    func testRingBufferOrder() {
        var s = TimeSeries<Double>(capacity: 3)
        XCTAssertNil(s.latest)
        s.append(1); s.append(2)
        XCTAssertEqual(s.values, [1, 2])
        s.append(3); s.append(4); s.append(5)
        XCTAssertEqual(s.values, [3, 4, 5])
        XCTAssertEqual(s.latest, 5)
        XCTAssertEqual(s.maximum, 5)
        s.removeAll()
        XCTAssertTrue(s.isEmpty)
    }

    func testOptionalSeriesMaximum() {
        var s = TimeSeries<Double?>(capacity: 4)
        s.append(nil); s.append(2); s.append(nil)
        XCTAssertEqual(s.maximum, 2)
        XCTAssertEqual(s.count, 3)
    }
}
