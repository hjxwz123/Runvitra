import XCTest
@testable import RunvitraCore

final class WebKitGroupingTests: XCTestCase {
    private let app = Fixtures.app(pid: 100, name: "codeg", bundle: "/Applications/codeg.app", id: "example.codeg")
    private let main = Fixtures.record(pid: 100, start: 10, name: "codeg", path: "/Applications/codeg.app/Contents/MacOS/codeg",
                                       cpu: .value(1), memory: .value(97_600_000), cpuDelta: 7)

    private func service(_ kind: String = "WebContent", pid: Int32 = 200, root: String = "") -> ProcessRecord {
        let name = "com.apple.WebKit." + kind
        let dir = root + "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
        return Fixtures.record(pid: pid, start: 20, ppid: 1, name: name,
                               path: dir + name + ".xpc/Contents/MacOS/" + name,
                               cpu: .value(3), memory: .value(722_800_000), readRate: .value(15), cpuDelta: 11, readDelta: 9)
    }

    private var webApp: AppDescriptor {
        AppDescriptor(pid: 200, bundleIdentifier: "com.apple.WebKit.WebContent", name: "codeg 网页内容",
                      bundlePath: nil, executablePath: service().executablePath, isRegular: false)
    }

    func testWorkspaceServicesCountExactlyOnce() throws {
        var web = service()
        web.activity.gpuPercent = .value(4)
        web.activity.networkReceiveRate = .value(22)
        web.activity.networkSendRate = .value(3)
        web.networkDelta = 250
        web.energyDeltaNanojoules = 305
        var gpu = service("GPU", pid: 201, root: "/System/Volumes/Preboot/Cryptexes/OS")
        gpu.memoryFootprint = .value(50_400_000)
        var net = service("Networking", pid: 202, root: "/System/Volumes/Preboot/Cryptexes/Incoming/OS")
        net.memoryFootprint = .value(4_800_000)
        let records = [web, gpu, net, main]
        let hosts = Dictionary(uniqueKeysWithValues: [web, gpu, net].map { ($0.identity, main.identity) })
        let gpuApp = Fixtures.app(pid: gpu.pid, name: "codeg Graphics and Media", bundle: nil, id: gpu.name, regular: false)
        let netApp = Fixtures.app(pid: net.pid, name: "codeg Networking", bundle: nil, id: net.name, regular: false)
        let sections = ProcessGrouper.group(records: records, apps: [webApp, app, gpuApp, netApp], webKitHosts: hosts)
        XCTAssertEqual(sections.map(\.category), [.apps])
        XCTAssertEqual(sections.first?.processCount, 4)
        let item = try XCTUnwrap(sections.first?.items.first)
        XCTAssertEqual(item.records.map(\.pid), [100, 200, 201, 202])
        XCTAssertEqual(item.memory.total, .value(875_600_000))
        XCTAssertEqual(item.cpu.total, .value(10))
        XCTAssertEqual(item.diskRead.total, .value(45))
        XCTAssertEqual(item.network.total, .value(25))
        XCTAssertEqual(item.gpu.total, .value(4))
        XCTAssertEqual(item.gpu.missingCount, 3)
        XCTAssertEqual(ProcessSearch("codeg").filter(sections).first?.processCount, 4)
        let deltas = HistoryDeltaBuilder.deltas(from: sections, interval: 2)
        XCTAssertEqual(deltas.map(\.key), [app.historyKey])
        let usage = try XCTUnwrap(deltas.first?.usage)
        XCTAssertEqual(usage.observedSeconds, 2)
        XCTAssertEqual(usage.peakMemoryBytes, 875_600_000)
        XCTAssertEqual(usage.cpuNanos, 40)
        XCTAssertEqual(usage.diskReadBytes, 27)
        XCTAssertEqual(usage.networkBytes, 250)
        XCTAssertEqual(usage.energyNanojoules, 305)
        let csv = ProcessCSVExporter.rows(sections: sections, cpuMode: .perCore, logicalCores: 8)
        XCTAssertEqual(csv.map { $0[1] }.sorted(), ["100", "200", "201", "202"])
        XCTAssertTrue(csv.allSatisfy { $0[6] == "codeg" })
        XCTAssertEqual(csv.first { $0[1] == "200" }?[2], "1") // don't rewrite PPID
    }

    func testSearchAndFilteringDoNotExpandControlScope() throws {
        let web = service("WebContent.EnhancedSecurity")
        let helper = Fixtures.record(pid: 300, start: 12, ppid: 100, path: app.bundlePath! + "/Contents/helper")
        let index = ProcessRecordIndex([main, web, helper])
        var secure = webApp
        secure.name = "“codeg”网页内容"
        let sections = ProcessGrouper.group(index: index, apps: [app, secure], webKitHosts: [web.identity: main.identity])
        let item = try XCTUnwrap(sections.first?.items.first)
        XCTAssertEqual(item.controlTarget?.identity, main.identity)
        XCTAssertEqual(item.terminationRecords(for: .forceKill, in: index).map(\.pid), [100, 300])
        let partial = ProcessGrouper.filter(sections) { $0.pid != 100 }
        XCTAssertEqual(partial.first?.items.first?.controlTarget?.pid, 300)
        for onlyWeb in [ProcessSearch("网页内容").filter(sections), ProcessSearch("codeg WebContent").filter(sections),
                        ProcessGrouper.filter(sections, including: { $0.pid == 200 })] {
            let row = try XCTUnwrap(onlyWeb.first?.items.first)
            XCTAssertEqual(row.records.map(\.pid), [200])
            XCTAssertNil(row.controlTarget)
            XCTAssertTrue(row.terminationRecords(for: .quit, in: index).isEmpty)
            XCTAssertTrue(row.terminationRecords(for: .forceKill, in: index).isEmpty)
        }
        XCTAssertEqual(ProcessItem.single(web).terminationRecords(for: .forceKill, in: index).map(\.pid), [200])
    }

    func testNoNameGuessingNoStaleOrCrossUserAttribution() {
        let web = service()
        let mapping = [web.identity: main.identity]
        func independent(_ host: ProcessRecord, _ child: ProcessRecord, _ descriptor: AppDescriptor,
                         _ hosts: [ProcessIdentity: ProcessIdentity], line: UInt = #line) {
            let sections = ProcessGrouper.group(records: [host, child], apps: [app, descriptor], webKitHosts: hosts)
            XCTAssertEqual(sections.flatMap(\.items).count, 2, line: line)
            XCTAssertEqual(sections.flatMap(\.items).flatMap(\.records).map(\.pid).sorted(), [100, 200], line: line)
        }
        independent(main, web, webApp, [:])
        var other = web
        other.uid += 1
        independent(main, other, webApp, mapping)
        other = web
        other.identity = ProcessIdentity(pid: 200, startMicroseconds: 21)
        independent(main, other, webApp, mapping)
        var replaced = main
        replaced.identity = ProcessIdentity(pid: 100, startMicroseconds: 22)
        independent(replaced, web, webApp, mapping)
        independent(replaced, web, webApp, [web.identity: replaced.identity])
        other = web
        other.executablePath = "/tmp" + web.executablePath!
        independent(main, other, webApp, mapping)
        var mismatch = webApp
        mismatch.bundleIdentifier = "com.apple.OtherService"
        independent(main, web, mismatch, mapping)
        mismatch = webApp
        mismatch.isRegular = true
        independent(main, web, mismatch, mapping)
        let orphan = ProcessGrouper.group(records: [web], apps: [webApp, app], webKitHosts: mapping)
        XCTAssertEqual(orphan.map(\.category), [.system])
        XCTAssertEqual(orphan.first?.items.first?.pid, web.pid)
    }

    func testInheritedLauncherResponsibilityAndUnknownServicesStaySeparate() {
        let web = service()
        for label in ["Other Web Content", "codeg Pro Web Content", "codegenerator 网页内容", web.name, nil] {
            var serviceApp = webApp
            serviceApp.name = label ?? ""
            let sections = ProcessGrouper.group(records: [main, web], apps: label == nil ? [app] : [app, serviceApp],
                                                webKitHosts: [web.identity: main.identity])
            XCTAssertEqual(sections.map(\.category), [.apps, .system])
            XCTAssertEqual(sections.first?.items.first?.records.map(\.pid), [100])
            XCTAssertEqual(sections.last?.items.first?.records.map(\.pid), [200])
        }
    }

    func testMultipleInstancesUseExactHostAndSortByCombinedMemory() {
        var second = app
        second.pid = 101
        let main2 = Fixtures.record(pid: 101, start: 11, path: app.executablePath, memory: .value(1))
        let web = service()
        let sections = ProcessGrouper.group(records: [main, main2, web], apps: [app, second, webApp],
                                            webKitHosts: [web.identity: main2.identity])
        let sorted = ProcessSort(key: .memory, ascending: false).flatten(sections)
        XCTAssertEqual(sorted.map(\.pid), [101, 100])
        XCTAssertEqual(sorted.first?.records.map(\.pid).sorted(), [101, 200])
        XCTAssertEqual(sorted.last?.records.map(\.pid), [100])
        XCTAssertEqual(HistoryDeltaBuilder.deltas(from: sections, interval: 1).first?.usage.peakMemoryBytes, 820_400_001)
    }
}
