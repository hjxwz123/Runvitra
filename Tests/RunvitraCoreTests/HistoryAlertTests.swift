import XCTest
@testable import RunvitraCore

final class HistoryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000) // 对齐到整点之后的某个时刻

    func delta(_ key: String, cpu: UInt64, isApp: Bool = true, read: UInt64 = 0) -> HistoryDelta {
        HistoryDelta(key: key, label: HistoryLabel(displayName: key, isApp: isApp, iconPath: nil),
                     usage: HistoryUsage(cpuNanos: cpu, diskReadBytes: read, peakMemoryBytes: 100, observedSeconds: 1))
    }

    func testRecordingBoundaryRejectsCachedAndStraddlingDeltas() throws {
        var window = HistoryWindow(start: 100)
        XCTAssertNil(window.advance(at: 99, networkTime: 98, topTime: 92))
        XCTAssertNil(window.advance(at: 101, networkTime: 98, topTime: 92))
        let baseline = try XCTUnwrap(window.advance(at: 102, networkTime: 101, topTime: 100))
        XCTAssertTrue(baseline.newSegment)
        var denied = Fixtures.record(pid: 8, cpuDelta: 900)
        denied.topFilledFields = [.cpuTime]
        denied.networkDelta = 500
        let own = Fixtures.record(pid: 9, cpuDelta: 33)
        let rows = [ProcessSection(category: .system, items: [.single(denied), .single(own)])]
        let first = HistoryDeltaBuilder.deltas(from: rows, interval: 1, window: baseline)
        XCTAssertEqual(first.reduce(0) { $0 + $1.usage.cpuNanos }, 33)
        XCTAssertTrue(first.allSatisfy { $0.usage.networkBytes == nil })
        let cached = try XCTUnwrap(window.advance(at: 103, networkTime: 101, topTime: 100))
        XCTAssertFalse(cached.includeNetwork)
        XCTAssertFalse(cached.includeTopCPU)
        let live = try XCTUnwrap(window.advance(at: 109, networkTime: 107, topTime: 106))
        let next = HistoryDeltaBuilder.deltas(from: rows, interval: 1, window: live)
        XCTAssertEqual(next.reduce(0) { $0 + $1.usage.cpuNanos }, 933)
        XCTAssertEqual(next.compactMap { $0.usage.networkBytes }, [500])
        XCTAssertFalse(live.newSegment)
        var db = HistoryDatabase(createdAt: t0)
        db.record([], at: t0, interval: 1)
        db.record([], at: t0.addingTimeInterval(1.5), interval: 1, newSegment: baseline.newSegment)
        XCTAssertEqual(db.coverage.count, 2)
        XCTAssertEqual(db.coverage.reduce(0) { $0 + $1.duration }, 2)
    }

    func testPauseRebasesRawCountersButKeepsAccumulatedNetwork() {
        var counter = MonotonicCounterAccumulator<Int32>()
        counter.update([42: 50])
        XCTAssertEqual(counter.update([42: 80])[42], 30)
        counter.resetBaseline()
        XCTAssertEqual(counter.update([42: 40_000])[42], 30)
        XCTAssertEqual(counter.update([42: 40_050])[42], 80)
    }

    func testRecordsIntoHourlyBuckets() {
        var db = HistoryDatabase(createdAt: t0)
        db.record([delta("app:a", cpu: 1_000_000_000)], at: t0, interval: 1)
        db.record([delta("app:a", cpu: 2_000_000_000)], at: t0.addingTimeInterval(1), interval: 1)
        db.record([delta("app:a", cpu: 5)], at: t0.addingTimeInterval(3600), interval: 1)
        XCTAssertEqual(db.buckets.count, 2)
        XCTAssertEqual(db.buckets[0].usage["app:a"]?.cpuNanos, 3_000_000_000)
        XCTAssertEqual(db.buckets[0].usage["app:a"]?.observedSeconds, 2)
    }

    func testSummaryRangeAndAppsOnly() {
        var db = HistoryDatabase(createdAt: t0)
        db.record([delta("app:a", cpu: 10), delta("path:/bin/x", cpu: 20, isApp: false)], at: t0, interval: 1)
        db.record([delta("app:b", cpu: 30)], at: t0.addingTimeInterval(-3 * 86400), interval: 1)
        let day = db.summary(range: .last24Hours, now: t0, appsOnly: false)
        XCTAssertEqual(day.map(\.key), ["path:/bin/x", "app:a"])
        let apps = db.summary(range: .last24Hours, now: t0, appsOnly: true)
        XCTAssertEqual(apps.map(\.key), ["app:a"])
        let week = db.summary(range: .last7Days, now: t0, appsOnly: true)
        XCTAssertEqual(Set(week.map(\.key)), ["app:a", "app:b"])
    }

    func testCoverageIsContiguousOnlyWithinTolerance() {
        var db = HistoryDatabase(createdAt: t0)
        for i in 0..<10 { db.extendCoverage(to: t0.addingTimeInterval(Double(i)), interval: 1) }
        XCTAssertEqual(db.coverage.count, 1)
        // 暂停 10 分钟后继续：新的一段。
        db.extendCoverage(to: t0.addingTimeInterval(600), interval: 1)
        XCTAssertEqual(db.coverage.count, 2)
        let covered = db.coveredSeconds(range: .lastHour, now: t0.addingTimeInterval(600))
        XCTAssertEqual(covered, 10 + 1, accuracy: 0.001)
    }

    func testCompactionMergesOldHoursIntoDaysAndDropsExpired() {
        var db = HistoryDatabase(createdAt: t0)
        let old = t0.addingTimeInterval(-5 * 86400)
        db.record([delta("app:a", cpu: 1_000_000_000)], at: old, interval: 1)
        db.record([delta("app:a", cpu: 1_000_000_000)], at: old.addingTimeInterval(3600), interval: 1)
        db.record([delta("path:/tiny", cpu: 1, isApp: false)], at: old, interval: 1)
        db.record([delta("app:a", cpu: 7)], at: t0, interval: 1)
        db.record([delta("app:z", cpu: 7)], at: t0.addingTimeInterval(-40 * 86400), interval: 1)
        db.compact(now: t0, retentionDays: 30)

        XCTAssertFalse(db.buckets.contains { $0.usage["app:z"] != nil }, "expired data removed")
        XCTAssertNil(db.labels["app:z"])
        let dayBuckets = db.buckets.filter { $0.granularity == .day }
        XCTAssertFalse(dayBuckets.isEmpty)
        let oldTotal = dayBuckets.compactMap { $0.usage["app:a"]?.cpuNanos }.reduce(0, +)
        XCTAssertEqual(oldTotal, 2_000_000_000)
        XCTAssertTrue(dayBuckets.contains { $0.usage["path:/tiny"]?.cpuNanos == 1 }, "compaction keeps small non-app totals")
        XCTAssertTrue(db.buckets.contains { $0.granularity == .hour && $0.usage["app:a"]?.cpuNanos == 7 })
    }

    func testCompactionDoesNotDropIdleProcessesOrDependOnFrequency() throws {
        var hourly = HistoryDatabase(createdAt: t0)
        let base = HistoryDatabase.dayStart(t0)
        for i in 0..<24 {
            var d = delta("path:idle", cpu: 20_000_000, isApp: false)
            d.usage.networkBytes = 100_000
            d.usage.energyNanojoules = 100
            d.usage.peakMemoryBytes = 134_217_728
            hourly.record([d], at: base.addingTimeInterval(Double(i) * 3600 + 5), interval: 1)
        }
        var once = hourly
        for h in 49...72 { hourly.compact(now: base.addingTimeInterval(Double(h) * 3600), retentionDays: 30) }
        once.compact(now: base.addingTimeInterval(72 * 3600), retentionDays: 30)
        XCTAssertEqual(hourly.buckets, once.buckets)
        let u = try XCTUnwrap(hourly.buckets.first?.usage["path:idle"])
        XCTAssertEqual(u.networkBytes, 2_400_000)
        XCTAssertEqual(u.energyNanojoules, 2400)
        XCTAssertEqual(u.peakMemoryBytes, 134_217_728)
        XCTAssertEqual(u.observedSeconds, 24)
    }

    func testRollingHourUsesSampleEndNotOverlappingHourBuckets() throws {
        let now = HistoryDatabase.hourStart(t0).addingTimeInterval(3480.5)
        let cutoff = now.addingTimeInterval(-3600)
        var db = HistoryDatabase(createdAt: cutoff.addingTimeInterval(-3600))
        var d = delta("app:x", cpu: 12, read: 42)
        d.usage.networkBytes = 500
        d.usage.energyNanojoules = 0
        d.usage.peakMemoryBytes = 999
        db.record([d], at: cutoff, interval: 1)
        d.usage.peakMemoryBytes = 10
        db.record([d], at: cutoff.addingTimeInterval(0.5), interval: 0.5)
        db = try JSONDecoder().decode(HistoryDatabase.self, from: JSONEncoder().encode(db))
        d.usage.peakMemoryBytes = 999
        db.record([d], at: cutoff.addingTimeInterval(1), interval: 0.5)
        db.record([d], at: now, interval: 1)
        db.record([d], at: now.addingTimeInterval(0.1), interval: 1)
        let u = try XCTUnwrap(db.summary(range: .lastHour, now: now, appsOnly: true).first?.usage)
        XCTAssertEqual(u.cpuNanos, 36)
        XCTAssertEqual(u.networkBytes, 1500)
        XCTAssertEqual(u.diskReadBytes, 126)
        XCTAssertEqual(u.peakMemoryBytes, 999)
        XCTAssertEqual(u.energyNanojoules, 0)
        XCTAssertEqual(u.observedSeconds, 3)
        XCTAssertEqual(db.usage(last: 3600, now: now)["app:x"], u)
        XCTAssertEqual(db.usage(last: 86400, now: now.addingTimeInterval(1))["app:x"]?.cpuNanos, 60)
    }

    func testMinuteSlotsHandleReorderingNewKeysAndMissingReadings() throws {
        var db = HistoryDatabase(createdAt: t0)
        var a = delta("a", cpu: 1, read: 8)
        var b = delta("b", cpu: 2, read: 0)
        let c = delta("c", cpu: 3, read: 1)
        a.usage.energyNanojoules = 0
        b.usage = HistoryUsage(cpuNanos: 2, diskWriteBytes: 777, peakMemoryBytes: 90,
                               observedSeconds: 0.25, networkBytes: 0, energyNanojoules: 1234)
        db.record([a, b], at: t0, interval: 1)
        db.record([b, c, a], at: t0.addingTimeInterval(0.25), interval: 0.25)
        db.record([c, b], at: t0.addingTimeInterval(60), interval: 0.25)
        let loaded = try JSONDecoder().decode(HistoryDatabase.self, from: JSONEncoder().encode(db))
        XCTAssertEqual(loaded, db)
        let rows = loaded.usage(last: 3600, now: t0.addingTimeInterval(3600))
        XCTAssertEqual(rows["a"], a.usage)
        XCTAssertEqual(rows["b"]?.observedSeconds, 0.5)
        XCTAssertEqual(rows["b"]?.diskWriteBytes, 1554)
        XCTAssertEqual(rows["b"]?.networkBytes, 0)
        XCTAssertEqual(rows["b"]?.energyNanojoules, 2468)
        XCTAssertEqual(rows["c"]?.cpuNanos, 6)
    }

    func testDiskReadingsDistinguishDeniedMeasuredZeroAndPartial() throws {
        var noAccess = Fixtures.record(pid: 10)
        noAccess.diskReadTotal = .denied
        noAccess.diskWriteTotal = .denied
        let measured = Fixtures.record(pid: 11, readDelta: 0, writeDelta: 9)
        func totals(_ members: [ProcessRecord]) throws -> HistoryUsage {
            let group = ProcessGroup(app: Fixtures.app(pid: 10, name: "App", bundle: nil), main: members.first,
                                     helpers: Array(members.dropFirst()))
            let sections = [ProcessSection(category: .apps, items: [.group(group)])]
            return try XCTUnwrap(HistoryDeltaBuilder.deltas(from: sections, interval: 2).first?.usage)
        }
        let denied = try totals([noAccess])
        XCTAssertFalse(denied.hasDiskRead)
        XCTAssertFalse(denied.hasDiskWrite)
        let zero = try totals([measured])
        XCTAssertTrue(zero.hasDiskRead)
        XCTAssertFalse(zero.partialDiskRead)
        let part = try totals([noAccess, measured])
        XCTAssertTrue(part.partialDiskRead)
        XCTAssertTrue(part.partialDiskWrite)
        XCTAssertEqual(part.diskWriteBytes, 9)
        var merged = denied
        merged.merge(zero)
        XCTAssertTrue(merged.partialDiskRead)
        let legacy = #"{"cpuNanos":1,"diskReadBytes":0,"diskWriteBytes":3,"peakMemoryBytes":4,"observedSeconds":5}"#
        let old = try JSONDecoder().decode(HistoryUsage.self, from: Data(legacy.utf8))
        XCTAssertFalse(old.hasDiskRead)
        XCTAssertTrue(old.hasDiskWrite)
    }

    func testLegacyBoundaryAndCorruptRecentIndexKeepHourlyTotals() throws {
        let end = HistoryDatabase.hourStart(t0).addingTimeInterval(2400)
        var original = HistoryDatabase(createdAt: end.addingTimeInterval(-4800))
        original.record([delta("old", cpu: 15)], at: end.addingTimeInterval(-3900), interval: 2)
        original.record([delta("current", cpu: 20)], at: end.addingTimeInterval(-20), interval: 2)
        let data = try JSONEncoder().encode(original)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "recentHour")
        var upgraded = try HistoryDatabase.load(from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(upgraded.hasIncompleteHour(now: end))
        upgraded.record([delta("current", cpu: 3)], at: end, interval: 2)
        let roundTrip = try HistoryDatabase.load(from: JSONEncoder().encode(upgraded))
        XCTAssertEqual(roundTrip.usage(last: 3600, now: end)["current"]?.cpuNanos, 23)
        XCTAssertNil(roundTrip.usage(last: 3600, now: end)["old"])
        XCTAssertEqual(roundTrip.usage(last: 86400, now: end)["old"]?.cpuNanos, 15)
        object["recentHour"] = ["minutes": "invalid"]
        let recovered = try HistoryDatabase.load(from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(recovered.buckets, original.buckets)
    }

    func testCodableRoundTrip() throws {
        var db = HistoryDatabase(createdAt: t0)
        db.record([delta("app:a", cpu: 42)], at: t0, interval: 2)
        let data = try JSONEncoder().encode(db)
        let back = try JSONDecoder().decode(HistoryDatabase.self, from: data)
        XCTAssertEqual(back, db)
    }

    func testClear() {
        var db = HistoryDatabase(createdAt: t0)
        db.record([delta("app:a", cpu: 42)], at: t0, interval: 2)
        db.clear(now: t0)
        XCTAssertTrue(db.buckets.isEmpty)
        XCTAssertTrue(db.coverage.isEmpty)
    }

    func testRecentAppLaunchesIgnorePollingOrderAndDuplicatePIDs() throws {
        var db = HistoryDatabase(createdAt: t0)
        let a = Fixtures.app(pid: 10, name: "Foo", bundle: "/Applications/Foo.app", id: "com.foo")
        let b = Fixtures.app(pid: 11, name: "Foo 2", bundle: nil, id: "com.foo")
        let helper = Fixtures.app(pid: 12, name: "Helper", bundle: nil, id: "com.foo", regular: false)
        let samples = [[a, b], [a, b], [b, a], [b, a, b, helper]]
        for (index, apps) in samples.enumerated() {
            let now = t0.addingTimeInterval(Double(index))
            db.observeApps(apps, at: now)
            let record = try XCTUnwrap(db.recentApps?[a.historyKey])
            XCTAssertEqual(record.launches, 2)
            XCTAssertEqual(record.firstSeen, t0)
            XCTAssertEqual(record.lastSeen, now)
            XCTAssertEqual(record.lastPID, apps.last(where: { $0.isRegular })?.pid)
            XCTAssertEqual(record.bundlePath, a.bundlePath)
        }
        XCTAssertEqual(db.recentApps?.count, 1)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.name, b.name)
        XCTAssertEqual(db.appsCoveredSeconds(last: 60, now: t0.addingTimeInterval(3)), 3)
        XCTAssertTrue(db.coverage.isEmpty)
    }

    func testRecentAppPIDDisappearanceAndReturnAcrossCodableRoundTrips() throws {
        var db = HistoryDatabase(createdAt: t0)
        let a = Fixtures.app(pid: 10, name: "Foo", bundle: "/Applications/Foo.app")
        let b = Fixtures.app(pid: 11, name: "Foo", bundle: a.bundlePath)
        let c = Fixtures.app(pid: 12, name: "Foo", bundle: a.bundlePath)
        db.observeApps([a, b], at: t0)
        db = try JSONDecoder().decode(HistoryDatabase.self, from: JSONEncoder().encode(db))
        db.observeApps([b, a], at: t0.addingTimeInterval(1))
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 2)
        db.observeApps([b, c], at: t0.addingTimeInterval(2))
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 3)
        db.observeApps([a, c, b], at: t0.addingTimeInterval(3))
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 4, "只有中断后返回的 a 算新启动")

        let now = t0.addingTimeInterval(4)
        db.observeApps([], at: now)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.lastPID, b.pid)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.lastSeen, t0.addingTimeInterval(3))
        db = try JSONDecoder().decode(HistoryDatabase.self, from: JSONEncoder().encode(db))
        db.observeApps([b, b], at: now)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 5, "观察到全部退出后，同 PID 重新出现也只计一次")
    }

    func testLegacyRecentAppRecordsUseLastPIDAndLastObservation() throws {
        let json = """
        {"version":1,"createdAt":0,"buckets":[],"labels":{},"coverage":[],
         "appCoverage":[{"start":0,"end":10}],"recentApps":{
            "app:foo":{"key":"app:foo","name":"Foo","firstSeen":0,"lastSeen":10,"lastPID":10,"launches":7},
            "app:bar":{"key":"app:bar","name":"Bar","firstSeen":0,"lastSeen":9,"lastPID":20,"launches":3}
         }}
        """
        var db = try JSONDecoder().decode(HistoryDatabase.self, from: Data(json.utf8))
        let a = Fixtures.app(pid: 10, name: "Foo", bundle: nil, id: "foo")
        let b = Fixtures.app(pid: 11, name: "Foo", bundle: nil, id: "foo")
        let bar = Fixtures.app(pid: 20, name: "Bar", bundle: nil, id: "bar")
        let now = Date(timeIntervalSinceReferenceDate: 11)
        var withoutCoverage = db
        withoutCoverage.appCoverage = nil
        withoutCoverage.observeApps([bar], at: now)
        XCTAssertEqual(withoutCoverage.recentApps?[bar.historyKey]?.launches, 3)

        db.observeApps([b, a, bar], at: now)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 8, "旧 lastPID 仍在运行，只加另一个实例")
        XCTAssertEqual(db.recentApps?[bar.historyKey]?.launches, 4, "旧记录在上次观察时已经退出")
        XCTAssertEqual(db.appsCoveredSeconds(last: 60, now: now), 11)
    }

    func testRecentAppClearAndTwelveHourExpiryResetLaunches() {
        var db = HistoryDatabase(createdAt: t0)
        let a = Fixtures.app(pid: 10, name: "Foo", bundle: nil, id: "foo")
        let b = Fixtures.app(pid: 11, name: "Foo", bundle: nil, id: "foo")
        db.observeApps([a, b], at: t0)
        let start = t0.addingTimeInterval(1)
        db.clear(now: start)
        XCTAssertEqual(db, HistoryDatabase(createdAt: start))
        db.observeApps([a, b], at: start)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 2)
        let boundary = start.addingTimeInterval(12 * 3600)
        db.observeApps([], at: boundary)
        XCTAssertEqual(db.recentApps(now: boundary).first?.launches, 2)
        let expired = boundary.addingTimeInterval(1)
        db.observeApps([], at: expired)
        XCTAssertEqual(db.recentApps?.count, 0)
        db.observeApps([b], at: expired)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.launches, 1)
        XCTAssertEqual(db.recentApps?[a.historyKey]?.firstSeen, expired)
    }

    func testDeltaBuilderGroupsHelpersIntoApp() {
        let bundle = "/Applications/Foo.app"
        let records = [
            Fixtures.record(pid: 10, path: bundle + "/Contents/MacOS/Foo", memory: .value(100), cpuDelta: 5, readDelta: 1),
            Fixtures.record(pid: 11, path: bundle + "/Contents/Helpers/h", memory: .value(50), cpuDelta: 7, readDelta: 2),
            Fixtures.record(pid: 12, path: "/usr/local/bin/tool", memory: .value(1), cpuDelta: 1),
            Fixtures.record(pid: 13, path: "/usr/local/bin/pending", memory: .denied),
        ]
        let sections = ProcessGrouper.group(records: records, apps: [Fixtures.app(pid: 10, name: "Foo", bundle: bundle, id: "com.foo")])
        let deltas = HistoryDeltaBuilder.deltas(from: sections, interval: 2)
        let app = deltas.first { $0.key == "app:com.foo" }
        XCTAssertEqual(app?.usage.cpuNanos, 12)
        XCTAssertEqual(app?.usage.diskReadBytes, 3)
        XCTAssertEqual(app?.usage.peakMemoryBytes, 150)
        XCTAssertEqual(app?.label.isApp, true)
        XCTAssertNotNil(deltas.first { $0.key == "path:/usr/local/bin/tool" })
        XCTAssertNil(deltas.first { $0.key == "path:/usr/local/bin/pending" }, "nothing measured, nothing recorded")
    }
}

final class AlertTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testFiresOnlyAfterSustainedDuration() {
        var d = SustainedThresholdDetector<String>(threshold: 80, duration: 10, cooldown: 60)
        XCTAssertTrue(d.update(["a": 90], at: t0).isEmpty)
        XCTAssertTrue(d.update(["a": 95], at: t0.addingTimeInterval(5)).isEmpty)
        let events = d.update(["a": 99], at: t0.addingTimeInterval(10))
        XCTAssertEqual(events.map(\.key), ["a"])
        XCTAssertEqual(events.first?.since, t0)
    }

    func testDropBelowResetsTimer() {
        var d = SustainedThresholdDetector<String>(threshold: 80, duration: 10, cooldown: 60)
        _ = d.update(["a": 90], at: t0)
        _ = d.update(["a": 10], at: t0.addingTimeInterval(5))
        XCTAssertTrue(d.update(["a": 90], at: t0.addingTimeInterval(11)).isEmpty)
        XCTAssertEqual(d.update(["a": 90], at: t0.addingTimeInterval(21)).count, 1)
    }

    func testCooldownPreventsRepeats() {
        var d = SustainedThresholdDetector<String>(threshold: 80, duration: 0, cooldown: 60)
        XCTAssertEqual(d.update(["a": 90], at: t0).count, 1)
        XCTAssertTrue(d.update(["a": 90], at: t0.addingTimeInterval(30)).isEmpty)
        XCTAssertEqual(d.update(["a": 90], at: t0.addingTimeInterval(61)).count, 1)
    }

    func testMissingKeyResets() {
        var d = SustainedThresholdDetector<String>(threshold: 80, duration: 10, cooldown: 60)
        _ = d.update(["a": 90], at: t0)
        _ = d.update([:], at: t0.addingTimeInterval(5))
        XCTAssertTrue(d.update(["a": 90], at: t0.addingTimeInterval(10)).isEmpty)
    }

    func testDefaultsAreOff() {
        XCTAssertFalse(AlertSettings().enabled)
    }
}
