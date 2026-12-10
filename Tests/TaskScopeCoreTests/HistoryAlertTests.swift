import XCTest
@testable import TaskScopeCore

final class HistoryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000) // 对齐到整点之后的某个时刻

    func delta(_ key: String, cpu: UInt64, isApp: Bool = true, read: UInt64 = 0) -> HistoryDelta {
        HistoryDelta(key: key, label: HistoryLabel(displayName: key, isApp: isApp, iconPath: nil),
                     usage: HistoryUsage(cpuNanos: cpu, diskReadBytes: read, peakMemoryBytes: 100, observedSeconds: 1))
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
        XCTAssertFalse(dayBuckets.contains { $0.usage["path:/tiny"] != nil }, "negligible non-app entries dropped from day buckets")
        XCTAssertTrue(db.buckets.contains { $0.granularity == .hour && $0.usage["app:a"]?.cpuNanos == 7 })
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
