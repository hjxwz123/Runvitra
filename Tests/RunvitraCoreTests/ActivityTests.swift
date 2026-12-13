import XCTest
@testable import RunvitraCore

final class ActivityMetricsTests: XCTestCase {
    func testExtrasBecomeRates() throws {
        var engine = ProcessMetricsEngine()
        var a = Fixtures.raw(pid: 10)
        a.extras = RawProcessExtras(
            processGroupID: 10,
            idleWakeups: .value(100),
            energyNanojoules: .value(1_000_000_000),
            networkBytesIn: .value(0),
            networkBytesOut: .value(0),
            gpuTimeNanos: .value(0),
            sleepAssertions: .value([])
        )
        let first = try XCTUnwrap(engine.ingest([a], timestamp: 0) { _ in "alice" }.first)
        XCTAssertEqual(first.activity.idleWakeupsRate.status, .pending)
        XCTAssertEqual(first.activity.cpuPowerMilliwatts.status, .pending)
        XCTAssertEqual(first.activity.energyTotalJoules.value, 1)
        XCTAssertEqual(first.activity.preventsSleep.value, false)

        var b = a
        b.extras.idleWakeups = .value(150)
        b.extras.energyNanojoules = .value(1_500_000_000) // +0.5 J in 2 s = 250 mW
        b.extras.networkBytesIn = .value(2000)
        b.extras.networkBytesOut = .value(1000)
        b.extras.gpuTimeNanos = .value(500_000_000) // 0.5 s in 2 s = 25%
        b.extras.sleepAssertions = .value(["PreventUserIdleSystemSleep"])
        let second = try XCTUnwrap(engine.ingest([b], timestamp: 2) { _ in "alice" }.first)
        XCTAssertEqual(try XCTUnwrap(second.activity.idleWakeupsRate.value), 25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(second.activity.cpuPowerMilliwatts.value), 250, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(second.activity.networkReceiveRate.value), 1000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(second.networkRate.value), 1500, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(second.gpuPercent.value), 25, accuracy: 0.001)
        XCTAssertEqual(second.networkDelta, 3000)
        XCTAssertEqual(second.energyDeltaNanojoules, 500_000_000)
        XCTAssertEqual(second.activity.preventsSleep.value, true)
        XCTAssertEqual(second.activity.processGroupID, 10)
    }

    /// nettop 每几秒才读一次：同一份读数沿用速率，新读数按真实间隔计算，不会出现 0 和双倍交替。
    func testNetworkRateHeldBetweenReadings() throws {
        var engine = ProcessMetricsEngine()
        var a = Fixtures.raw(pid: 11)
        a.extras.networkBytesIn = .value(0)
        a.extras.networkBytesOut = .value(0)
        a.extras.networkSampleTime = 0
        _ = engine.ingest([a], timestamp: 0) { _ in "u" }

        var b = a
        b.extras.networkBytesIn = .value(4000)       // nettop 在 t=4 读到 4000 字节
        b.extras.networkSampleTime = 4
        let fresh = try XCTUnwrap(engine.ingest([b], timestamp: 4) { _ in "u" }.first)
        XCTAssertEqual(try XCTUnwrap(fresh.activity.networkReceiveRate.value), 1000, accuracy: 0.001)
        XCTAssertEqual(fresh.networkDelta, 4000)

        // t=5、t=6：还是 t=4 的读数，沿用 1000 B/s，不重复计入累计量。
        for t in [5.0, 6.0] {
            let held = try XCTUnwrap(engine.ingest([b], timestamp: t) { _ in "u" }.first)
            XCTAssertEqual(try XCTUnwrap(held.activity.networkReceiveRate.value), 1000, accuracy: 0.001)
            XCTAssertNil(held.networkDelta)
        }

        var c = b
        c.extras.networkBytesIn = .value(10_000)     // t=8 读到 10000：6000 字节 / 4 秒
        c.extras.networkSampleTime = 8
        let next = try XCTUnwrap(engine.ingest([c], timestamp: 8) { _ in "u" }.first)
        XCTAssertEqual(try XCTUnwrap(next.activity.networkReceiveRate.value), 1500, accuracy: 0.001)
        XCTAssertEqual(next.networkDelta, 6000)
    }

    func testNettopFailurePreservesOnlyTheLastGoodCounterAndSourceTime() throws {
        var engine = ProcessMetricsEngine()
        var window = HistoryWindow(start: 0)
        var sample = Fixtures.raw(pid: 12)
        func read(_ tick: Double, source: Double?, bytes: UInt64) -> (ProcessRecord, UInt64?) {
            sample.extras.networkSampleTime = source
            sample.extras.networkBytesIn = source == nil ? .unavailable : .value(bytes)
            sample.extras.networkBytesOut = source == nil ? .unavailable : .value(bytes / 2)
            sample.extras.networkPacketsIn = source == nil ? .unavailable : .value(bytes / 10)
            sample.extras.networkPacketsOut = source == nil ? .unavailable : .value(bytes / 20)
            let records = engine.ingest([sample], timestamp: tick) { _ in "u" }
            let gate = window.advance(at: tick, networkTime: source, topTime: nil)
            let sections = ProcessGrouper.group(records: records, apps: [])
            let delta = HistoryDeltaBuilder.deltas(from: sections, interval: 1, window: gate)
            return (records[0], delta.first?.usage.networkBytes)
        }
        _ = read(2, source: 1, bytes: 0)
        XCTAssertEqual(read(8, source: 7, bytes: 100).1, 150)
        for tick in [14.0, 15.0] {
            let (failed, history) = read(tick, source: nil, bytes: 0)
            XCTAssertEqual(failed.activity.networkReceiveRate.status, .unavailable)
            XCTAssertEqual(failed.activity.networkReceivedTotal.status, .unavailable)
            XCTAssertNil(failed.networkDelta)
            XCTAssertNil(history)
        }
        let (fresh, history) = read(21, source: 19, bytes: 400)
        XCTAssertEqual(fresh.activity.networkReceiveRate.value, 25)
        XCTAssertEqual(fresh.activity.networkSendRate.value, 12.5)
        XCTAssertEqual(fresh.activity.networkPacketsInRate.value, 2.5)
        XCTAssertEqual(fresh.activity.networkPacketsOutRate.value, 1.25)
        XCTAssertEqual(history, 450)
        XCTAssertNil(read(22, source: 19, bytes: 400).1)

        _ = read(25, source: nil, bytes: 0)
        window = HistoryWindow(start: 26)
        _ = read(27, source: nil, bytes: 0)
        let (live, crossed) = read(33, source: 31, bytes: 640)
        XCTAssertEqual(live.networkDelta, 360)
        XCTAssertNil(crossed)
        XCTAssertEqual(read(39, source: 37, bytes: 660).1, 30)
        _ = read(40, source: nil, bytes: 0)
        sample.identity = ProcessIdentity(pid: 12, startMicroseconds: 2_000_000)
        XCTAssertNil(read(45, source: 43, bytes: 900).0.networkDelta)
        engine.reset()
        XCTAssertNil(read(51, source: 49, bytes: 960).0.networkDelta)
    }

    func testUnsupportedExtrasStayUnsupported() throws {
        var engine = ProcessMetricsEngine()
        let raw = Fixtures.raw(pid: 3)
        _ = engine.ingest([raw], timestamp: 0) { _ in "x" }
        let r = try XCTUnwrap(engine.ingest([raw], timestamp: 1) { _ in "x" }.first)
        XCTAssertEqual(r.networkRate.status, .unsupported)
        XCTAssertEqual(r.gpuPercent.status, .unsupported)
        XCTAssertEqual(r.activity.cpuPowerMilliwatts.status, .unsupported)
        XCTAssertNil(r.networkDelta)
    }

    func testDeniedExtrasAreDeniedNotZero() throws {
        var extras = RawProcessExtras()
        extras.markCounters(.denied)
        extras.markTaskInfo(.denied)
        var raw = Fixtures.raw(pid: 4, uid: 0, cpu: .denied, memory: .denied)
        raw.extras = extras
        var engine = ProcessMetricsEngine()
        _ = engine.ingest([raw], timestamp: 0) { _ in "root" }
        let r = try XCTUnwrap(engine.ingest([raw], timestamp: 1) { _ in "root" }.first)
        XCTAssertEqual(r.activity.idleWakeupsRate.status, .denied)
        XCTAssertEqual(r.activity.contextSwitches.status, .denied)
        XCTAssertEqual(r.activity.virtualSize.status, .denied)
    }

    func testHistoryCollectsNetworkAndEnergyOnlyWhenMeasured() {
        var withNet = Fixtures.record(pid: 1, cpuDelta: 10)
        withNet.networkDelta = 500
        withNet.energyDeltaNanojoules = 7
        let without = Fixtures.record(pid: 2, cpuDelta: 10)
        let sections = [ProcessSection(category: .background, items: [.single(withNet), .single(without)])]
        let deltas = HistoryDeltaBuilder.deltas(from: sections, interval: 1)
        let byName = Dictionary(uniqueKeysWithValues: deltas.map { ($0.label.displayName, $0.usage) })
        XCTAssertEqual(byName["proc1"]?.networkBytes, 500)
        XCTAssertEqual(byName["proc1"]?.energyNanojoules, 7)
        XCTAssertNil(byName["proc2"]?.networkBytes)

        var u = HistoryUsage()
        u.merge(HistoryUsage(networkBytes: 5))
        u.merge(HistoryUsage())
        XCTAssertEqual(u.networkBytes, 5)
    }

    func testHistoryDecodesOldFilesWithoutNetwork() throws {
        let json = #"{"cpuNanos":1,"diskReadBytes":2,"diskWriteBytes":3,"peakMemoryBytes":4,"observedSeconds":5}"#
        let usage = try JSONDecoder().decode(HistoryUsage.self, from: Data(json.utf8))
        XCTAssertEqual(usage.cpuNanos, 1)
        XCTAssertNil(usage.networkBytes)
    }

    func testNewSortKeys() {
        var a = Fixtures.record(pid: 1)
        var b = Fixtures.record(pid: 2)
        a.activity.networkReceiveRate = .value(10)
        a.activity.networkSendRate = .value(0)
        b.activity.networkReceiveRate = .denied
        b.activity.networkSendRate = .denied
        let sort = ProcessSort(key: .network, ascending: true)
        XCTAssertTrue(sort.areInIncreasingOrder(a, b), "measured values sort before statuses")
        a.activity.idleWakeupsRate = .value(1)
        b.activity.idleWakeupsRate = .value(5)
        XCTAssertTrue(ProcessSort(key: .idleWakeups, ascending: false).areInIncreasingOrder(b, a))
        for key in ProcessSortKey.allCases {
            _ = ProcessSort(key: key, ascending: true).compare(a, b)
            _ = ProcessSort(key: key, ascending: true).compare(ProcessItem.single(a), ProcessItem.single(b))
        }
    }
}

final class GroupActivitySortTests: XCTestCase {
    private var order = ProcessItemOrder()

    private func group(_ main: ProcessRecord, _ helpers: [ProcessRecord]) -> ProcessGroup {
        ProcessGroup(app: Fixtures.app(pid: main.pid, name: "App", bundle: nil), main: main, helpers: helpers)
    }

    /// 分别核对表格使用的下标排序和直接比较，期望值不从比较器推导。
    private func check(_ key: ProcessSortKey, _ items: [ProcessItem], ascending: [Int32], descending: [Int32], line: UInt = #line) {
        for up in [true, false] {
            let sort = ProcessSort(key: key, ascending: up)
            let expected = up ? ascending : descending
            let indices = order.indices(for: items, sort: sort)
            XCTAssertEqual(indices.map { items[$0].pid }, expected, key.rawValue, line: line)
            XCTAssertEqual(items.sorted(by: sort.areInIncreasingOrder).map(\.pid), expected, key.rawValue, line: line)
        }
    }

    func testTotalsIncludeHiddenHelpersAndSkipMissingMembers() {
        func total<V: ExpressibleByIntegerLiteral>(_ key: ProcessSortKey, _ field: WritableKeyPath<ProcessRecord, Measured<V>>) {
            func record(_ pid: Int32, _ value: Measured<V>) -> ProcessRecord {
                var r = Fixtures.record(pid: pid)
                r[keyPath: field] = value
                return r
            }
            let main = record(10, .value(6))
            var app = group(main, [record(11, .value(5)), record(12, .denied)])
            app.visibleMembers = [main] // 搜索只命中主进程，组行仍显示 6 + 5 = 11。
            let items: [ProcessItem] = [.single(record(30, .value(12))), .group(app), .single(record(20, .value(10)))]
            check(key, items, ascending: [20, 10, 30], descending: [30, 10, 20])
        }
        total(.cpu, \.cpuCorePercent)
        total(.cpuTime, \.cpuTimeTotal)
        total(.threads, \.threadCount)
        total(.runningThreads, \.activity.runningThreads)
        total(.idleWakeups, \.activity.idleWakeupsRate)
        total(.memory, \.memoryFootprint)
        total(.realMemory, \.residentMemory)
        total(.peakMemory, \.activity.peakFootprint)
        total(.compressedMemory, \.activity.compressedMemory)
        total(.purgeableMemory, \.activity.purgeableMemory)
        total(.machPorts, \.activity.machPorts)
        total(.powerScore, \.activity.powerScore)
        total(.power, \.activity.cpuPowerMilliwatts)
        total(.energy, \.activity.energyTotalJoules)
        total(.diskRead, \.diskReadRate)
        total(.diskWrite, \.diskWriteRate)
        total(.diskReadTotal, \.diskReadTotal)
        total(.diskWriteTotal, \.diskWriteTotal)
        total(.network, \.activity.networkReceiveRate)
        total(.networkReceive, \.activity.networkReceiveRate)
        total(.networkSend, \.activity.networkSendRate)
        total(.networkReceivedTotal, \.activity.networkReceivedTotal)
        total(.networkSentTotal, \.activity.networkSentTotal)
        total(.packetsIn, \.activity.networkPacketsInTotal)
        total(.packetsOut, \.activity.networkPacketsOutTotal)
        total(.gpu, \.activity.gpuPercent)
        total(.gpuTime, \.activity.gpuTimeTotal)
    }

    func testPowerScoreRefreshesWithStableNameAndPIDTies() {
        func record(_ pid: Int32, _ name: String, _ score: Measured<Double>) -> ProcessRecord {
            var r = Fixtures.record(pid: pid, name: name)
            r.activity.powerScore = score
            return r
        }
        var app = group(record(10, "Z", .denied), [record(11, "Helper", .value(0))])
        let pending = group(record(30, "A", .denied), [record(31, "Helper", .pending)])
        var items: [ProcessItem] {
            [.single(record(40, "App", .value(0))), .group(pending), .group(app),
             .single(record(20, "A", .value(0))), .single(record(1, "A", .unavailable))]
        }
        check(.powerScore, items, ascending: [20, 10, 40, 30, 1], descending: [20, 10, 40, 30, 1])
        app.helpers[0].activity.powerScore = .value(3)
        check(.powerScore, items, ascending: [20, 40, 10, 30, 1], descending: [10, 20, 40, 30, 1])
    }

    func testGroupFlagsUseAnyTrueThenAnyFalseThenFirstStatus() {
        func record(_ pid: Int32, _ flag: Measured<Bool>) -> ProcessRecord {
            var r = Fixtures.record(pid: pid, name: "App")
            r.activity.hasWindows = flag
            r.activity.sandboxed = flag
            r.activity.sleepAssertions = flag.map { $0 ? ["assertion"] : [] }
            return r
        }
        let items: [ProcessItem] = [
            .group(group(record(10, .value(false)), [record(11, .value(true)), record(12, .value(true))])),
            .group(group(record(20, .denied), [record(21, .value(false))])),
            .group(group(record(30, .denied), [record(31, .pending)])),
            .single(record(40, .unavailable)), .single(record(5, .value(true))),
        ]
        for key in [ProcessSortKey.preventingSleep, .sandbox, .windowed] {
            check(key, items, ascending: [20, 5, 10, 40, 30], descending: [5, 10, 20, 40, 30])
        }
    }

    func testDiskRequiresBothRatesPerMember() {
        let partial = Fixtures.record(pid: 10, readRate: .value(100), writeRate: .denied)
        let complete = Fixtures.record(pid: 11, readRate: .value(2), writeRate: .value(3))
        let other = Fixtures.record(pid: 20, readRate: .value(6))
        let pending = Fixtures.record(pid: 30, readRate: .pending, writeRate: .value(100))
        check(.disk, [.group(group(partial, [complete])), .single(pending), .single(other)],
              ascending: [10, 20, 30], descending: [20, 10, 30])
        XCTAssertTrue(ProcessSort(key: .disk, ascending: false).areInIncreasingOrder(complete, partial))
    }

    func testByteCountersKeepIntegerPrecision() {
        var main = Fixtures.record(pid: 10), helper = Fixtures.record(pid: 11), other = Fixtures.record(pid: 20)
        main.activity.networkSentTotal = .value(1 << 53)
        other.activity.networkSentTotal = main.activity.networkSentTotal
        helper.activity.networkSentTotal = .value(1)
        check(.networkSentTotal, [.single(other), .group(group(main, [helper]))], ascending: [20, 10], descending: [10, 20])
    }

    func testGroupMetadataUsesDisplayedPathAndFallbackProcess() {
        let app = Fixtures.app(pid: 10, name: "App", bundle: "/A.app")
        var helper = Fixtures.record(pid: 90, path: "/Z"), other = Fixtures.record(pid: 50, path: "/M")
        helper.nice = nil
        other.activity.processGroupID = 50
        var row = ProcessGroup(app: app, main: Fixtures.record(pid: 10, path: "/Y"), helpers: [helper])
        check(.path, [.group(row), .single(other)], ascending: [10, 50], descending: [50, 10])
        row.visibleMembers = [helper]
        let items: [ProcessItem] = [.group(row), .single(other)]
        check(.path, items, ascending: [50, 90], descending: [90, 50])
        check(.pid, items, ascending: [50, 90], descending: [90, 50])
        check(.nice, items, ascending: [50, 90], descending: [50, 90])
        check(.processGroup, items, ascending: [50, 90], descending: [50, 90])
    }
}

final class ViewFilterTreeTests: XCTestCase {
    func testFilters() {
        var mine = Fixtures.record(pid: 10, uid: 501, user: "alice", cpu: .value(3))
        mine.activity.hasWindows = .value(true)
        let root = Fixtures.record(pid: 11, uid: 0, user: "root", cpu: .denied)
        let service = Fixtures.record(pid: 12, uid: 88, user: "_windowserver", cpu: .value(0))
        let bob = Fixtures.record(pid: 13, uid: 502, user: "bob", cpu: .value(0))
        let all = [mine, root, service, bob]
        func names(_ f: ProcessViewFilter, selected: Set<ProcessIdentity> = []) -> [Int32] {
            all.filter { f.includes($0, currentUID: 501, selected: selected) }.map(\.pid)
        }
        XCTAssertEqual(names(.all), [10, 11, 12, 13])
        XCTAssertEqual(names(.mine), [10])
        XCTAssertEqual(names(.system), [11, 12])
        XCTAssertEqual(names(.otherUsers), [13])
        XCTAssertEqual(names(.active), [10])
        XCTAssertEqual(names(.inactive), [12, 13], "denied CPU is in neither active nor inactive")
        XCTAssertEqual(ProcessViewFilter.active.undecidableCount(all), 1)
        XCTAssertEqual(names(.windowed), [10])
        XCTAssertEqual(names(.selected, selected: [bob.identity]), [13])
    }

    func testTreeBuildsByParentAndHandlesPIDReuse() {
        let launchd = Fixtures.record(pid: 1, start: 100, ppid: 0, name: "launchd")
        let app = Fixtures.record(pid: 50, start: 200, ppid: 1, name: "App")
        let helper = Fixtures.record(pid: 60, start: 300, ppid: 50, name: "Helper")
        // 父 PID 70 指向一个比自己晚启动的进程：PID 已被复用，不能挂在它下面。
        let orphan = Fixtures.record(pid: 80, start: 400, ppid: 70, name: "Orphan")
        let reused = Fixtures.record(pid: 70, start: 500, ppid: 1, name: "Reused")
        let tree = ProcessTree.build([helper, orphan, app, launchd, reused], sort: ProcessSort(key: .pid, ascending: true))
        XCTAssertEqual(tree.map(\.record.pid), [1, 80])
        XCTAssertEqual(tree[0].children.map(\.record.pid), [50, 70])
        XCTAssertEqual(tree[0].children[0].children.map(\.record.pid), [60])
        XCTAssertEqual(ProcessTree.flatten(tree).count, 5)
    }

    func testTreeKeepsAncestorsOfMatches() {
        let launchd = Fixtures.record(pid: 1, start: 100, ppid: 0, name: "launchd")
        let app = Fixtures.record(pid: 50, start: 200, ppid: 1, name: "App")
        let helper = Fixtures.record(pid: 60, start: 300, ppid: 50, name: "Needle")
        let other = Fixtures.record(pid: 61, start: 300, ppid: 1, name: "Other")
        let tree = ProcessTree.build([launchd, app, helper, other], sort: .default) { $0.name == "Needle" }
        let flat = ProcessTree.flatten(tree)
        XCTAssertEqual(flat.map(\.record.pid), [1, 50, 60])
        XCTAssertEqual(flat.map(\.isContextOnly), [true, true, false])
    }

    func testTreeSelfParentIsRoot() {
        let kernel = Fixtures.record(pid: 0, start: 0, ppid: 0, name: "kernel_task")
        XCTAssertEqual(ProcessTree.build([kernel], sort: .default).count, 1)
    }
}

final class NettopTests: XCTestCase {
    func testParsesCSV() throws {
        let text = """
        time,,interface,state,bytes_in,bytes_out,rx_dupe,rx_ooo,re-tx,rtt_avg,rcvsize,tx_win,tc_class,tc_mgt,cc_algo,P,C,R,W,arch,
        12:00:00.000001,launchd.1,,,0,0,0,0,0,,0,0,,,,,,,,,
        12:00:00.000002,Google Chrome He.4321,,,12345,678,0,0,0,,0,0,,,,,,,,,
        12:00:00.000003,mDNSResponder.250,,,99,11,0,0,0,,0,0,,,,,,,,,
        """
        let parsed = try XCTUnwrap(NettopParser.parse(text))
        XCTAssertEqual(parsed[4321], .init(bytesIn: 12345, bytesOut: 678))
        XCTAssertEqual(parsed[250], .init(bytesIn: 99, bytesOut: 11))
        XCTAssertEqual(parsed[1], .init(bytesIn: 0, bytesOut: 0))
    }

    func testOnlyLastSampleIsKept() throws {
        let text = """
        time,,bytes_in,bytes_out,
        12:00:00,a.1,10,10,
        time,,bytes_in,bytes_out,
        12:00:01,a.1,20,30,
        """
        XCTAssertEqual(try XCTUnwrap(NettopParser.parse(text))[1], .init(bytesIn: 20, bytesOut: 30))
    }

    func testRejectsUnknownFormat() {
        XCTAssertNil(NettopParser.parse("nettop: error\n"))
        XCTAssertNil(NettopParser.parse(""))
        XCTAssertEqual(NettopParser.parse("time,,bytes_in,bytes_out,\n")?.count, 0)
    }

    func testPIDField() {
        XCTAssertEqual(NettopParser.pid(fromProcessField: "com.apple.WebKit.Networking.987"), 987)
        XCTAssertNil(NettopParser.pid(fromProcessField: "noPid"))
        XCTAssertNil(NettopParser.pid(fromProcessField: "trailing."))
    }

    func testFirstTrafficAfterObservedZeroAndExistingConnections() {
        var bytes = MonotonicCounterAccumulator<Int32>()
        XCTAssertEqual(bytes.update([1: 900]), [1: 0]) // 首次启动前的流量不算
        XCTAssertEqual(bytes.update([1: 910, 2: 1024], previouslyZero: [2]), [1: 10, 2: 1024])
        XCTAssertEqual(bytes.update([2: 1200], previouslyZero: [2])[2], 1200)
        bytes.resetBaseline()
        XCTAssertEqual(bytes.update([2: 99_000])[2], 1200)
        XCTAssertEqual(bytes.update([2: 99_005])[2], 1205)
    }

    func testMonotonicAccumulator() {
        var acc = MonotonicCounterAccumulator<Int32>()
        XCTAssertEqual(acc.update([1: 100]), [1: 0], "first sight is the baseline")
        XCTAssertEqual(acc.update([1: 150]), [1: 50])
        XCTAssertEqual(acc.update([1: 20]), [1: 50], "a closed connection lowers the raw value; nothing is added")
        XCTAssertEqual(acc.update([1: 30]), [1: 60])
        XCTAssertEqual(acc.update([:]), [1: 60], "keeps totals when connections disappear")
        XCTAssertEqual(acc.update([1: 5]), [1: 65], "after disappearing, the baseline is 0")
        acc.retain([])
        XCTAssertTrue(acc.values.isEmpty)
    }
}

final class BatteryAndSignalTests: XCTestCase {
    func testBatteryHealthReport() throws {
        let data = Data(#"{"SPPowerDataType":[{}, {"sppower_battery_health_info":{"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"97%","sppower_battery_cycle_count":27}}]}"#.utf8)
        let report = try XCTUnwrap(BatteryHealthReport.parse(data))
        XCTAssertEqual(report.condition, "Good")
        XCTAssertEqual(report.maximumCapacity, 97)
        XCTAssertEqual(report.cycles, 27)
        let numeric = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":96}}]}"#.utf8)
        XCTAssertEqual(BatteryHealthReport.parse(numeric)?.maximumCapacity, 96)
        let invalid = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":false}}]}"#.utf8)
        XCTAssertNil(BatteryHealthReport.parse(invalid))
        XCTAssertNil(BatteryHealthReport.parse(Data("invalid".utf8)))
        XCTAssertNil(BatteryHealthReport.parse(Data(#"{"SPPowerDataType":[]}"#.utf8)))
        XCTAssertNil(BatteryHealthReport.parse(Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"120%"}}]}"#.utf8)))
    }

    func testBatteryTemperatureSources() throws {
        var source: [String: Any] = ["Type": "InternalBattery", "Current Capacity": 42, "Max Capacity": 100]
        let raw = ["Temperature": 2610]
        let reading = try XCTUnwrap(BatteryStatus.from(description: source, smartBattery: raw))
        XCTAssertEqual(reading.temperature, 26.1)
        XCTAssertNil(reading.health)
        XCTAssertNil(BatteryStatus.from(description: source, smartBattery: ["Temperature": 0])?.temperature)
        source["BatteryHealth"] = " "
        source["BatteryHealthCondition"] = "Check Battery"
        XCTAssertEqual(BatteryStatus.from(description: source)?.health, "Check Battery")
        XCTAssertNil(BatteryStatus.from(description: source, smartBattery: ["CycleCount": -1])?.cycleCount)
        XCTAssertNil(BatteryStatus.from(description: ["Type": "UPS", "Current Capacity": 54]))
        source["Temperature"] = 27
        XCTAssertEqual(BatteryStatus.from(description: source, smartBattery: raw)?.temperature, 27)
        source["Temperature"] = 999
        XCTAssertEqual(BatteryStatus.from(description: source, smartBattery: raw)?.temperature, 26.1)
    }

    func testBatteryFromDescription() throws {
        let d: [String: Any] = [
            "Type": "InternalBattery", "Name": "InternalBattery-0", "Is Present": true,
            "Current Capacity": 80, "Max Capacity": 100, "Is Charging": false,
            "Power Source State": "Battery Power", "Time to Empty": 125, "BatteryHealth": "Good",
        ]
        let b = try XCTUnwrap(BatteryStatus.from(description: d))
        XCTAssertEqual(b.chargePercent, 80)
        XCTAssertEqual(b.powerSource, .battery)
        XCTAssertEqual(b.timeRemaining.value, 125 * 60)
        XCTAssertEqual(b.stateTitle, "正在使用电池")

        var calculating = d
        calculating["Time to Empty"] = -1
        XCTAssertEqual(BatteryStatus.from(description: calculating)?.timeRemaining.status, .pending)

        XCTAssertNil(BatteryStatus.from(description: ["Type": "UPS"]))
        XCTAssertNil(BatteryStatus.from(description: ["Type": "InternalBattery", "Is Present": false]))
    }

    func testChargeStateUsesBatteryCurrent() throws {
        let ac: [String: Any] = [
            "Type": "InternalBattery", "Current Capacity": 64, "Max Capacity": 100, "Is Charging": false,
            "Power Source State": "AC Power", "Time to Full Charge": 52,
        ]
        // Is Charging 还是 false，但电池控制器报告有 1.5 A 充入：正在充电。
        let charging = try XCTUnwrap(BatteryStatus.from(description: ac, smartBattery: ["InstantAmperage": 1500, "Voltage": 12_600]))
        XCTAssertEqual(charging.chargeState, .charging)
        XCTAssertEqual(charging.stateTitle, "正在充电")
        XCTAssertEqual(charging.timeRemaining.value, 52 * 60)
        XCTAssertEqual(try XCTUnwrap(charging.power), 18.9, accuracy: 0.001)

        // 接着电源、没有电流（例如充电上限）：未充电，不显示剩余时间。
        let held = try XCTUnwrap(BatteryStatus.from(description: ac, smartBattery: ["InstantAmperage": 0]))
        XCTAssertEqual(held.chargeState, .notCharging)
        XCTAssertEqual(held.timeRemaining.status, .unavailable)

        var full = ac
        full["Is Charged"] = true
        full["Current Capacity"] = 100
        XCTAssertEqual(BatteryStatus.from(description: full)?.chargeState, .charged)

        // IOPowerSources 还没反应过来，但电池控制器已经检测到电源：按接通电源处理。
        var lagging = ac
        lagging["Power Source State"] = "Battery Power"
        let plugged = try XCTUnwrap(BatteryStatus.from(description: lagging, smartBattery: ["ExternalConnected": true, "Amperage": 900]))
        XCTAssertEqual(plugged.powerSource, .ac)
        XCTAssertEqual(plugged.chargeState, .charging)

        // 有符号电流以无符号 64 位整数出现。
        XCTAssertEqual(BatteryStatus.signedInteger(NSNumber(value: UInt64(18_446_744_073_709_551_116))), -500)
        XCTAssertEqual(BatteryStatus.signedInteger(NSNumber(value: -320)), -320)
        let discharging = try XCTUnwrap(BatteryStatus.from(description: lagging, smartBattery: ["Amperage": NSNumber(value: UInt64(18_446_744_073_709_551_116))]))
        XCTAssertEqual(discharging.chargeState, .discharging)
        XCTAssertEqual(discharging.amperage, -500)
    }

    func testBatteryLevel() {
        func level(_ p: Double) -> BatteryStatus.Level {
            BatteryStatus(name: "b", chargePercent: p, powerSource: .battery, chargeState: .discharging, timeRemaining: .pending, health: nil).level
        }
        XCTAssertEqual(level(5), .critical)
        XCTAssertEqual(level(15), .low)
        XCTAssertEqual(level(35), .medium)
        XCTAssertEqual(level(80), .high)
    }

    func testSignals() {
        XCTAssertEqual(ProcessSignal.allCases.count, ProcessSignal.menuOrder.count)
        XCTAssertFalse(ProcessSignal.resume.isDestructive)
        XCTAssertTrue(ProcessSignal.stop.isDestructive)
        XCTAssertEqual(Set(ProcessSignal.allCases.map(\.name)).count, ProcessSignal.allCases.count)
    }

    func testSystemTotals() {
        let i = NetworkInterfaceCounters(bsdName: "en0", displayName: "Wi-Fi", kind: .wifi, bytesIn: 10, bytesOut: 20, packetsIn: 1, packetsOut: 2, linkSpeedBitsPerSecond: nil, isUp: true, isConfigured: true, addresses: [])
        let lo = NetworkInterfaceCounters(bsdName: "lo0", displayName: nil, kind: .loopback, bytesIn: 1000, bytesOut: 1000, packetsIn: 9, packetsOut: 9, linkSpeedBitsPerSecond: nil, isUp: true, isConfigured: true, addresses: [])
        var engine = SystemMetricsEngine()
        let raw = SystemRawSample(cpuTicks: [], memory: .unavailable, disks: [], interfaces: [i, lo], gpus: [], loadAverage: nil, bootDate: nil)
        _ = engine.ingest(raw, timestamp: 0)
        var raw2 = raw
        raw2.interfaces[0].packetsIn = 11
        let m = engine.ingest(raw2, timestamp: 1)
        XCTAssertEqual(m.totalReceivePacketRate.value, 10)
        XCTAssertEqual(m.networkTotals.packetsIn, 11)
        XCTAssertEqual(m.networkTotals.bytesIn, 10, "loopback is excluded")
    }
}
