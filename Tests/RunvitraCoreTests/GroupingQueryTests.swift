import XCTest
@testable import RunvitraCore

final class GroupingTests: XCTestCase {
    let chrome = "/Applications/Google Chrome.app"

    func testSharedIndexRejectsReusedPID() {
        let old = Fixtures.record(pid: 123, start: 1)
        let new = Fixtures.record(pid: 123, start: 2)
        let index = ProcessRecordIndex([new])
        XCTAssertEqual(index[new.pid]?.identity, new.identity)
        XCTAssertEqual(index[new.identity]?.pid, new.pid)
        XCTAssertNil(index[old.identity])
        XCTAssertNil(index[Int32(999)])
        let sections = ProcessGrouper.group(index: index, apps: [])
        XCTAssertEqual(sections.first?.processCount, 1)
        XCTAssertEqual(sections.first?.items.first?.records.first?.identity, new.identity)
    }

    func testGroupSnapshotDoesNotFollowReusedPIDOrNewHelpers() {
        let app = Fixtures.app(pid: 100, name: "Browser", bundle: chrome)
        let main = Fixtures.record(pid: 100, start: 10)
        let helper = Fixtures.record(pid: 101, start: 20)
        let group = ProcessGroup(app: app, main: main, helpers: [helper])
        let row = ProcessItem.group(group)
        let original = ProcessRecordIndex([main, helper])
        XCTAssertEqual(row.id, "app:100:10")
        XCTAssertEqual(group.expansionID, row.id)
        XCTAssertEqual(row.terminationRecords(for: .quit, in: original).map(\.identity), [main.identity])
        XCTAssertEqual(row.terminationRecords(for: .forceKill, in: original).map(\.identity), [main.identity, helper.identity])
        XCTAssertEqual(ProcessItem.single(main).terminationRecords(for: .forceKill, in: original).map(\.identity), [main.identity])

        let replacement = Fixtures.record(pid: 100, start: 30)
        let restarted = ProcessGroup(app: app, main: replacement, helpers: [helper])
        XCTAssertNotEqual(group.id, restarted.id)
        XCTAssertNotEqual(group.expansionID, restarted.expansionID)
        let newMain = ProcessRecordIndex([replacement, helper])
        XCTAssertTrue(row.terminationRecords(for: .quit, in: newMain).isEmpty)
        XCTAssertTrue(row.terminationRecords(for: .forceKill, in: newMain).isEmpty, "主进程失效时不能仅向剩下的辅助进程发送信号")

        let changed = ProcessRecordIndex([main, Fixtures.record(pid: 101, start: 40), Fixtures.record(pid: 102)])
        XCTAssertEqual(row.terminationRecords(for: .forceKill, in: changed).map(\.identity), [main.identity])
    }

    func testMissingMainUsesDistinctStableHelperIdentity() throws {
        let app = Fixtures.app(pid: 100, name: "Browser", bundle: chrome)
        let a = Fixtures.record(pid: 101, start: 12, path: chrome + "/helper1")
        let b = Fixtures.record(pid: 102, start: 13, path: chrome + "/helper2")
        let sections = ProcessGrouper.group(records: [b, a], apps: [app])
        let row = try XCTUnwrap(sections.first?.items.first)
        XCTAssertEqual(row.id, "helper:101:12")
        XCTAssertNotEqual(row.id, ProcessItem.single(a).id)
        XCTAssertEqual(row.pid, a.pid)
        XCTAssertEqual(row.primary?.identity, a.identity)
        XCTAssertEqual(ProcessSort(key: .pid, ascending: false).flatten(sections).first?.id, row.id)
        let index = ProcessRecordIndex([Fixtures.record(pid: 100), a, b])
        XCTAssertEqual(row.terminationRecords(for: .quit, in: index).map(\.identity), [a.identity])
        XCTAssertEqual(row.terminationRecords(for: .forceKill, in: index).map(\.identity), [a.identity, b.identity])
        let reused = Fixtures.record(pid: 101, start: 99, path: chrome + "/helper1")
        XCTAssertNotEqual(row.id, ProcessGroup(app: app, main: nil, helpers: [reused, b]).id)
        XCTAssertTrue(row.terminationRecords(for: .forceKill, in: ProcessRecordIndex([reused, b])).isEmpty)
    }

    func testViewFilterScopesGroupActionsWithoutLosingExpansion() throws {
        let main = Fixtures.record(pid: 100, path: chrome + "/browser", cpu: .value(1))
        let a = Fixtures.record(pid: 101, ppid: 100, path: chrome + "/helper1", cpu: .value(3))
        let b = Fixtures.record(pid: 102, ppid: 100, path: chrome + "/helper2", cpu: .value(0))
        let index = ProcessRecordIndex([main, a, b])
        let original = ProcessGrouper.group(index: index, apps: [Fixtures.app(pid: 100, name: "Browser", bundle: chrome)])
        let full = try XCTUnwrap(original.first?.items.first)
        let selected = ProcessGrouper.filter(original) { ProcessViewFilter.selected.includes($0, currentUID: 501, selected: [a.identity]) }
        let row = try XCTUnwrap(selected.first?.items.first)
        guard case .group(let group) = row else { return XCTFail("必须仍能展开筛选后的应用组") }
        XCTAssertEqual(group.expansionID, full.id)
        XCTAssertNotEqual(row.id, full.id)
        XCTAssertEqual(row.primary?.identity, a.identity)
        XCTAssertEqual(row.cpu.total, .value(3))
        XCTAssertEqual(row.terminationRecords(for: .quit, in: index).map(\.identity), [a.identity])
        XCTAssertEqual(row.terminationRecords(for: .forceKill, in: index).map(\.identity), [a.identity])

        let active = ProcessGrouper.filter(original) { ProcessViewFilter.active.includes($0, currentUID: 501, selected: []) }
        let partial = try XCTUnwrap(active.first?.items.first)
        XCTAssertEqual(partial.primary?.identity, main.identity)
        XCTAssertEqual(partial.terminationRecords(for: .forceKill, in: index).map(\.identity), [main.identity, a.identity])
        XCTAssertTrue(ProcessSearch("helper2").filter(active).isEmpty)
        let searched = try XCTUnwrap(ProcessSearch("helper1").filter(active).first?.items.first)
        XCTAssertEqual(searched.id, row.id)
        XCTAssertEqual(searched.terminationRecords(for: .forceKill, in: index).map(\.identity), [a.identity])
        XCTAssertEqual(full.records.map(\.pid), [100, 101, 102])
    }

    func testFilteringOutAncestorsDoesNotRegroupMultipleInstances() throws {
        let apps = [Fixtures.app(pid: 10, name: "Foo", bundle: chrome), Fixtures.app(pid: 20, name: "Foo", bundle: chrome)]
        let records = [Fixtures.record(pid: 10), Fixtures.record(pid: 20), Fixtures.record(pid: 11, ppid: 10),
                       Fixtures.record(pid: 12, ppid: 11, path: chrome + "/helper")]
        let sections = ProcessGrouper.group(records: records, apps: apps)
        let filtered = ProcessGrouper.filter(sections) { $0.pid == 12 }
        let row = try XCTUnwrap(filtered.first?.items.first)
        guard case .group(let g) = row else { return XCTFail() }
        XCTAssertEqual(g.app.pid, 10)
        XCTAssertEqual(row.pid, 12)
        XCTAssertNil(g.main)
    }

    func testHelpersInsideBundleAreGrouped() {
        let records = [
            Fixtures.record(pid: 100, name: "Google Chrome", path: chrome + "/Contents/MacOS/Google Chrome", cpu: .value(10)),
            Fixtures.record(pid: 101, ppid: 100, name: "Google Chrome Helper", path: chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", cpu: .value(5)),
            Fixtures.record(pid: 200, name: "bash", path: "/bin/bash"),
            Fixtures.record(pid: 300, name: "node", path: "/usr/local/bin/node"),
        ]
        let sections = ProcessGrouper.group(records: records, apps: [Fixtures.app(pid: 100, name: "Google Chrome", bundle: chrome, id: "com.google.Chrome")])
        XCTAssertEqual(sections.map(\.category), [.apps, .background, .system])
        guard case .group(let g) = sections[0].items[0] else { return XCTFail() }
        XCTAssertEqual(g.helpers.map(\.pid), [101])
        XCTAssertEqual(g.cpu.total, .value(15))
        XCTAssertEqual(sections[1].items.map(\.pid), [300])
        XCTAssertEqual(sections[2].items.map(\.pid), [200])
    }

    func testDifferentUserIsNotGrouped() {
        let records = [
            Fixtures.record(pid: 100, uid: 501, path: chrome + "/Contents/MacOS/Google Chrome"),
            Fixtures.record(pid: 101, uid: 0, user: "root", path: chrome + "/Contents/Helpers/updater"),
        ]
        let sections = ProcessGrouper.group(records: records, apps: [Fixtures.app(pid: 100, name: "Google Chrome", bundle: chrome)])
        guard case .group(let g) = sections[0].items[0] else { return XCTFail() }
        XCTAssertTrue(g.helpers.isEmpty)
        XCTAssertEqual(sections[1].items.map(\.pid), [101])
    }

    func testPathOutsideBundleIsNotGroupedEvenIfChild() {
        // 由应用启动的子进程，但可执行文件不在应用包内：没有可靠依据，不聚合。
        let records = [
            Fixtures.record(pid: 100, path: "/Applications/Terminal.app/Contents/MacOS/Terminal"),
            Fixtures.record(pid: 101, ppid: 100, path: "/bin/zsh"),
        ]
        let sections = ProcessGrouper.group(records: records, apps: [Fixtures.app(pid: 100, name: "Terminal", bundle: "/Applications/Terminal.app")])
        guard case .group(let g) = sections[0].items[0] else { return XCTFail() }
        XCTAssertTrue(g.helpers.isEmpty)
    }

    func testReusedParentDoesNotClaimHelperOrItsUsageAndActions() throws {
        let newer = Fixtures.record(pid: 50, start: 30, path: chrome + "/main", cpuDelta: 3)
        let older = Fixtures.record(pid: 60, start: 5, path: chrome + "/main", cpuDelta: 4)
        let helper = Fixtures.record(pid: 80, start: 10, ppid: 50, path: chrome + "/helper", cpuDelta: 7)
        let apps = [50, 60].map { Fixtures.app(pid: Int32($0), name: "Browser", bundle: chrome, id: "browser") }
        let index = ProcessRecordIndex([newer, older, helper])
        XCTAssertNil(index.parent(of: helper))
        let sections = ProcessGrouper.group(index: index, apps: apps)
        let rows = sections.flatMap(\.items)
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            XCTAssertEqual(row.terminationRecords(for: .forceKill, in: index).map(\.pid), [row.pid])
        }
        let deltas = HistoryDeltaBuilder.deltas(from: sections, interval: 1)
        XCTAssertEqual(deltas.first { $0.key == "app:browser" }?.usage.cpuNanos, 7)
        XCTAssertEqual(deltas.first { $0.key == "path:" + chrome + "/helper" }?.usage.cpuNanos, 7)
        let csv = ProcessCSVExporter.rows(sections: sections, cpuMode: .totalCapacity, logicalCores: 8)
        XCTAssertEqual(csv.first { $0[1] == "80" }?[6], "")
        let single = ProcessGrouper.group(records: [newer, helper], apps: [apps[0]])
        XCTAssertEqual(single.flatMap(\.items).count, 2, "A later single instance is not the original owner either")
    }

    func testEachAncestorMustPredateItsImmediateChild() {
        let main = Fixtures.record(pid: 10, start: 1)
        let other = Fixtures.record(pid: 20, start: 2)
        let helper = Fixtures.record(pid: 13, start: 20, ppid: 12, path: chrome + "/helper")
        let intermediate = Fixtures.record(pid: 12, start: 10, ppid: 11)
        let apps = [10, 20].map { Fixtures.app(pid: Int32($0), name: "Browser", bundle: chrome) }
        for start in [UInt64(9), 10, 11] {
            // PID 11 predates the leaf in all cases, but can be newer than PID 12.
            let link = Fixtures.record(pid: 11, start: start, ppid: 10)
            let index = ProcessRecordIndex([main, other, link, intermediate, helper])
            let sections = ProcessGrouper.group(index: index, apps: apps)
            let members = sections.flatMap(\.items).first { $0.pid == 10 }?.records.map(\.pid)
            XCTAssertEqual(members, start <= 10 ? [10, 13] : [10])
        }
    }

    func testAmbiguousInstancesResolvedByAncestryOrLeftAlone() {
        let bundle = "/Applications/Foo.app"
        let records = [
            Fixtures.record(pid: 10, path: bundle + "/Contents/MacOS/Foo"),
            Fixtures.record(pid: 20, path: bundle + "/Contents/MacOS/Foo"),
            Fixtures.record(pid: 11, ppid: 10, path: bundle + "/Contents/Helpers/h"),
            Fixtures.record(pid: 99, ppid: 1, path: bundle + "/Contents/Helpers/h"),
        ]
        let apps = [Fixtures.app(pid: 10, name: "Foo", bundle: bundle), Fixtures.app(pid: 20, name: "Foo", bundle: bundle)]
        let sections = ProcessGrouper.group(records: records, apps: apps)
        let groups = sections[0].items.compactMap { item -> ProcessGroup? in
            if case .group(let g) = item { return g } else { return nil }
        }
        XCTAssertEqual(groups.first(where: { $0.app.pid == 10 })?.helpers.map(\.pid), [11])
        XCTAssertEqual(groups.first(where: { $0.app.pid == 20 })?.helpers.map(\.pid), [])
        // 99 无法确认属于哪个实例，留在后台进程。
        XCTAssertEqual(sections.first(where: { $0.category == .background })?.items.map(\.pid), [99])
    }

    func testNestedAppIsItsOwnGroupNotAHelper() {
        let xcode = "/Applications/Xcode.app"
        let sim = xcode + "/Contents/Developer/Applications/Simulator.app"
        let records = [
            Fixtures.record(pid: 1, name: "launchd", path: "/sbin/launchd"),
            Fixtures.record(pid: 10, path: xcode + "/Contents/MacOS/Xcode"),
            Fixtures.record(pid: 20, path: sim + "/Contents/MacOS/Simulator"),
            Fixtures.record(pid: 21, path: sim + "/Contents/XPCServices/x.xpc/Contents/MacOS/x"),
        ]
        let apps = [Fixtures.app(pid: 10, name: "Xcode", bundle: xcode), Fixtures.app(pid: 20, name: "Simulator", bundle: sim)]
        let sections = ProcessGrouper.group(records: records, apps: apps)
        let groups = sections[0].items.compactMap { item -> ProcessGroup? in
            if case .group(let g) = item { return g } else { return nil }
        }
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first(where: { $0.app.pid == 20 })?.helpers.map(\.pid), [21], "longest bundle match wins")
        XCTAssertEqual(groups.first(where: { $0.app.pid == 10 })?.helpers.map(\.pid), [])
    }

    func testIndexedGroupingKeepsDirectoryBoundariesAndAmbiguousNestedInstances() {
        let outer = "/Applications/Test.app"
        let inner = outer + "/Contents/Tools/Worker.app"
        let records = [
            Fixtures.record(pid: 10, path: outer + "/main"),
            Fixtures.record(pid: 20, path: inner + "/main"),
            Fixtures.record(pid: 21, path: inner + "/main"),
            Fixtures.record(pid: 22, path: inner + "/helper"),
            Fixtures.record(pid: 23, path: outer + "x/helper"),
            Fixtures.record(pid: 24, path: outer + "/helper"),
        ]
        let apps = [Fixtures.app(pid: 10, name: "Test", bundle: outer + "/"),
                    Fixtures.app(pid: 20, name: "Worker", bundle: inner),
                    Fixtures.app(pid: 21, name: "Worker", bundle: inner)]
        let sections = ProcessGrouper.group(records: records, apps: apps)
        XCTAssertEqual(sections.first { $0.category == .background }?.items.map(\.pid), [22, 23])
        XCTAssertEqual(sections.first?.items.first?.records.map(\.pid), [10, 24])
    }

    func testAccessoryAppInSystemLocationGoesToSystemSection() {
        let records = [Fixtures.record(pid: 50, path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")]
        let apps = [Fixtures.app(pid: 50, name: "Dock", bundle: "/System/Library/CoreServices/Dock.app", regular: false)]
        let sections = ProcessGrouper.group(records: records, apps: apps)
        XCTAssertEqual(sections.map(\.category), [.system])
    }

    func testUnknownPathFallsBackOnUID() {
        let records = [Fixtures.record(pid: 70, uid: 0, path: nil), Fixtures.record(pid: 71, uid: 501, path: nil)]
        let sections = ProcessGrouper.group(records: records, apps: [])
        XCTAssertEqual(sections.first(where: { $0.category == .system })?.items.map(\.pid), [70])
        XCTAssertEqual(sections.first(where: { $0.category == .background })?.items.map(\.pid), [71])
    }

    func testBundlePathHelpers() {
        XCTAssertEqual(BundlePath.outermostAppBundle(of: "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B"), "/Applications/A.app")
        XCTAssertEqual(BundlePath.outermostAppBundle(of: "/Applications/A.app"), "/Applications/A.app")
        XCTAssertNil(BundlePath.outermostAppBundle(of: "/usr/bin/true"))
        XCTAssertTrue(BundlePath.isInside("/A.app/x", bundle: "/A.app"))
        XCTAssertFalse(BundlePath.isInside("/A.app", bundle: "/A.app"))
        XCTAssertFalse(BundlePath.isInside("/A.appx/y", bundle: "/A.app"))
        XCTAssertTrue(BundlePath.isSystemLocation("/usr/libexec/foo"))
        XCTAssertFalse(BundlePath.isSystemLocation("/usr/local/bin/foo"))
    }
}

final class SearchSortTests: XCTestCase {
    func sections() -> [ProcessSection] {
        let bundle = "/Applications/Safari.app"
        let records = [
            Fixtures.record(pid: 100, name: "Safari", path: bundle + "/Contents/MacOS/Safari", cpu: .value(1), memory: .value(500)),
            Fixtures.record(pid: 101, name: "Safari Web Content", path: bundle + "/Contents/XPCServices/WebContent.xpc/Contents/MacOS/Safari Web Content", cpu: .value(30), memory: .value(100)),
            Fixtures.record(pid: 300, name: "zsh", path: "/usr/local/bin/zsh", cpu: .value(5), memory: .value(10)),
            Fixtures.record(pid: 301, uid: 0, user: "root", name: "agentd", path: "/usr/local/bin/agentd", cpu: .denied, memory: .denied),
            Fixtures.record(pid: 302, name: "Ünïcode", path: "/opt/x/Ünïcode", cpu: .value(2), memory: .value(20)),
        ]
        return ProcessGrouper.group(records: records, apps: [Fixtures.app(pid: 100, name: "Safari", bundle: bundle, id: "com.apple.Safari")])
    }

    func testSearchMatchesNamesPathsUsersAndPIDs() {
        XCTAssertEqual(ProcessSearch("zsh").filter(sections()).flatMap(\.items).map(\.pid), [300])
        XCTAssertEqual(ProcessSearch("ROOT").filter(sections()).flatMap(\.items).map(\.pid), [301])
        XCTAssertEqual(ProcessSearch("30").filter(sections()).flatMap(\.items).map(\.pid).sorted(), [300, 301, 302])
        XCTAssertEqual(ProcessSearch("unicode").filter(sections()).flatMap(\.items).map(\.pid), [302], "diacritic insensitive")
        XCTAssertEqual(ProcessSearch("/opt/x").filter(sections()).flatMap(\.items).map(\.pid), [302])
        XCTAssertTrue(ProcessSearch("   ").isEmpty)
    }

    func testSearchByAppNameKeepsWholeGroup() {
        let result = ProcessSearch("com.apple.safari").filter(sections())
        guard case .group(let g) = result[0].items[0] else { return XCTFail() }
        XCTAssertEqual(g.visibleMembers.count, 2)
    }

    func testSearchByHelperShowsOnlyMatchingMembers() {
        let result = ProcessSearch("web content").filter(sections())
        guard case .group(let g) = result[0].items[0] else { return XCTFail() }
        XCTAssertEqual(g.visibleMembers.map(\.pid), [101])
        XCTAssertEqual(g.cpu.total, .value(31), "aggregate still covers all members")
        let row = result[0].items[0]
        XCTAssertEqual(row.pid, 101)
        XCTAssertEqual(row.records.map(\.pid), [101])
        XCTAssertEqual(result[0].processCount, 1)
        let index = ProcessRecordIndex(g.members)
        XCTAssertEqual(row.terminationRecords(for: .quit, in: index).map(\.pid), [101])
        XCTAssertEqual(row.terminationRecords(for: .forceKill, in: index).map(\.pid), [101])
    }

    func testMultipleTermsAreAnded() {
        XCTAssertEqual(ProcessSearch("safari 101").filter(sections()).flatMap(\.items).count, 1)
        XCTAssertTrue(ProcessSearch("zsh root").filter(sections()).isEmpty)
    }

    func testItemOrderMatchesComparatorAcrossSnapshots() {
        var order = ProcessItemOrder()
        var items = sections().flatMap(\.items)
        func compare(_ rows: [ProcessItem]) {
            for key in [ProcessSortKey.cpu, .memory, .name, .pid] {
                for ascending in [true, false] {
                    let sort = ProcessSort(key: key, ascending: ascending)
                    let indices = order.indices(for: rows, sort: sort)
                    XCTAssertEqual(indices.map { rows[$0].id }, rows.sorted(by: sort.areInIncreasingOrder).map(\.id))
                }
            }
        }
        compare(items)
        items.append(.single(Fixtures.record(pid: 420, name: "zsh", cpu: .value(5), memory: .value(10))))
        compare(items)
        items[items.count - 1] = .single(Fixtures.record(pid: 420, name: "zsh", cpu: .value(80), memory: .denied))
        compare(items)
        items[items.count - 1] = .single(Fixtures.record(pid: 420, name: "new", cpu: .pending))
        compare(items)
        compare(Array(items.reversed().dropFirst()))
        compare([])
    }

    func testSortByCPUDescendingWithDeniedLast() {
        let sorted = ProcessSort(key: .cpu, ascending: false).sort(sections())
        let background = sorted.first(where: { $0.category == .background })!
        XCTAssertEqual(background.items.map(\.pid), [300, 302, 301])
        let asc = ProcessSort(key: .cpu, ascending: true).sort(sections())
        XCTAssertEqual(asc.first(where: { $0.category == .background })!.items.map(\.pid), [302, 300, 301])
    }

    func testGroupMembersSorted() {
        let sorted = ProcessSort(key: .memory, ascending: false).sort(sections())
        guard case .group(let g) = sorted[0].items[0] else { return XCTFail() }
        XCTAssertEqual(g.visibleMembers.map(\.pid), [100, 101])
    }

    func testFlattenSortsAcrossSections() {
        let flat = ProcessSort(key: .cpu, ascending: false).flatten(sections())
        XCTAssertEqual(flat.map(\.pid), [100, 300, 302, 301])
    }

    func testNameSortIsNumericAndCaseInsensitive() {
        let records = [Fixtures.record(pid: 1, name: "proc10"), Fixtures.record(pid: 2, name: "Proc2"), Fixtures.record(pid: 3, name: "proc1")]
        let sort = ProcessSort(key: .name, ascending: true)
        XCTAssertEqual(records.sorted(by: sort.areInIncreasingOrder).map(\.pid), [3, 2, 1])
    }

    func testTieBreakIsStable() {
        let records = [Fixtures.record(pid: 9, name: "b"), Fixtures.record(pid: 8, name: "a"), Fixtures.record(pid: 7, name: "a")]
        let sort = ProcessSort(key: .cpu, ascending: false)
        XCTAssertEqual(records.sorted(by: sort.areInIncreasingOrder).map(\.pid), [7, 8, 9])
    }
}
