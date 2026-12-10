import XCTest
@testable import TaskScopeCore

final class GroupingTests: XCTestCase {
    let chrome = "/Applications/Google Chrome.app"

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
    }

    func testMultipleTermsAreAnded() {
        XCTAssertEqual(ProcessSearch("safari 101").filter(sections()).flatMap(\.items).count, 1)
        XCTAssertTrue(ProcessSearch("zsh root").filter(sections()).isEmpty)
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
