import XCTest
@testable import TaskScopeCore

final class PortsTests: XCTestCase {
    private func record(pid: Int32, name: String, ports: Measured<ProcessPorts>) -> ProcessRecord {
        var r = Fixtures.record(pid: pid, name: name)
        r.activity.ports = ports
        return r
    }

    private let web = ProcessPorts(listening: [
        ListeningPort(transport: .tcp, port: 5173, address: "127.0.0.1"),
        ListeningPort(transport: .tcp, port: 3000, address: "*"),
        ListeningPort(transport: .tcp, port: 3000, address: "[::1]"),
        ListeningPort(transport: .udp, port: 5353),
        ListeningPort(transport: .tcp, port: 3000, address: "*"), // 重复项
    ], establishedTCP: 4)

    func testSortsDeduplicatesAndSummarizes() {
        XCTAssertEqual(web.listening.count, 4)
        XCTAssertEqual(web.listening.first, ListeningPort(transport: .tcp, port: 3000, address: "*"))
        XCTAssertEqual(web.ports(.tcp), [3000, 5173])
        XCTAssertEqual(web.ports(.udp), [5353])
        XCTAssertEqual(web.summary, "TCP 3000, 5173 · UDP 5353")
        XCTAssertEqual(web.lowestPort, 3000)
        XCTAssertTrue(web.contains(port: 5353))
        XCTAssertFalse(web.contains(port: 80))
        XCTAssertTrue(web.detail.contains("TCP 127.0.0.1:5173"))
        XCTAssertTrue(web.detail.contains("已建立的 TCP 连接：4"))
        XCTAssertEqual(ProcessPorts.empty.summary, "")
        XCTAssertEqual(web.csvValue, "tcp/*:3000;tcp/[::1]:3000;tcp/127.0.0.1:5173;udp/*:5353")
    }

    func testDisplayAddress() {
        XCTAssertEqual(ListeningPort.displayAddress("0.0.0.0"), "*")
        XCTAssertEqual(ListeningPort.displayAddress("[::]"), "*")
        XCTAssertEqual(ListeningPort.displayAddress("127.0.0.1"), "127.0.0.1")
    }

    func testMergeKeepsDeniedMembersVisible() {
        let a = ProcessPorts(listening: [ListeningPort(transport: .tcp, port: 8080)], establishedTCP: 1)
        let b = ProcessPorts(listening: [ListeningPort(transport: .tcp, port: 9090)], establishedTCP: 2)
        let merged = ProcessPorts.merge([.value(a), .denied, .value(b)])
        XCTAssertEqual(merged.ports.value?.ports(.tcp), [8080, 9090])
        XCTAssertEqual(merged.ports.value?.establishedTCP, 3)
        XCTAssertEqual(merged.missing, 1)

        let none = ProcessPorts.merge([.denied, .denied])
        XCTAssertEqual(none.ports.status, .denied)
        XCTAssertEqual(none.missing, 0)
    }

    func testSearchTermParsing() {
        XCTAssertEqual(PortSearchTerm.parse("3000")?.port, 3000)
        XCTAssertEqual(PortSearchTerm.parse("3000")?.portOnly, false)
        XCTAssertEqual(PortSearchTerm.parse(":443")?.port, 443)
        XCTAssertEqual(PortSearchTerm.parse(":443")?.portOnly, true)
        XCTAssertNil(PortSearchTerm.parse("70000"))
        XCTAssertNil(PortSearchTerm.parse(":"))
        XCTAssertNil(PortSearchTerm.parse("node"))
    }

    func testSearchMatchesPorts() {
        let node = record(pid: 812, name: "node", ports: .value(web))
        let pid3000 = record(pid: 3000, name: "other", ports: .value(.empty))
        let root = record(pid: 90, name: "mDNSResponder", ports: .denied)

        XCTAssertTrue(ProcessSearch("3000").matches(node))
        XCTAssertTrue(ProcessSearch("3000").matches(pid3000))        // 纯数字也匹配 PID
        XCTAssertTrue(ProcessSearch(":3000").matches(node))
        XCTAssertFalse(ProcessSearch(":3000").matches(pid3000))      // 带冒号只匹配端口
        XCTAssertFalse(ProcessSearch(":5353").matches(root))         // 读不到端口的进程不会被当成命中
        XCTAssertTrue(ProcessSearch("node :5173").matches(node))
        XCTAssertFalse(ProcessSearch("517").matches(node))           // 端口要求完全相同
    }

    func testSortPutsListenersFirstInBothDirections() {
        let a = record(pid: 1, name: "a", ports: .value(ProcessPorts(listening: [ListeningPort(transport: .tcp, port: 8080)])))
        let b = record(pid: 2, name: "b", ports: .value(ProcessPorts(listening: [ListeningPort(transport: .tcp, port: 22)])))
        let c = record(pid: 3, name: "c", ports: .value(.empty))
        let d = record(pid: 4, name: "d", ports: .denied)
        let records = [d, c, a, b]

        let up = records.sorted(by: ProcessSort(key: .ports, ascending: true).areInIncreasingOrder).map(\.name)
        XCTAssertEqual(up, ["b", "a", "c", "d"])
        let down = records.sorted(by: ProcessSort(key: .ports, ascending: false).areInIncreasingOrder).map(\.name)
        XCTAssertEqual(down, ["a", "b", "c", "d"])
    }

    func testGroupPortsAndCSV() {
        var main = record(pid: 500, name: "Studio", ports: .value(ProcessPorts(listening: [ListeningPort(transport: .tcp, port: 4000)])))
        var helper = record(pid: 501, name: "Studio Helper", ports: .value(ProcessPorts(listening: [ListeningPort(transport: .udp, port: 4001)])))
        helper.parentPID = 500
        helper.executablePath = "/Applications/Studio.app/Contents/Frameworks/Studio Helper.app/Contents/MacOS/Studio Helper"
        main.executablePath = "/Applications/Studio.app/Contents/MacOS/Studio"
        let app = Fixtures.app(pid: 500, name: "Studio", bundle: "/Applications/Studio.app", id: "com.example.studio")
        let sections = ProcessGrouper.group(records: [main, helper], apps: [app])
        let item = sections.flatMap(\.items).first { $0.displayName == "Studio" }
        XCTAssertEqual(item?.ports.ports.value?.summary, "TCP 4000 · UDP 4001")

        let csv = ProcessCSVExporter.export(sections: sections, cpuMode: .perCore, logicalCores: 4, includeBOM: false)
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertTrue(lines[0].hasSuffix(",listening_ports,established_tcp_connections"))
        XCTAssertTrue(lines.contains { $0.hasSuffix(",tcp/*:4000,0") })
        XCTAssertTrue(lines.contains { $0.hasSuffix(",udp/*:4001,0") })
    }

    func testEngineCarriesPortsThrough() {
        var engine = ProcessMetricsEngine()
        var raw = Fixtures.raw(pid: 42)
        raw.extras.ports = .value(web)
        let records = engine.ingest([raw], timestamp: 1) { _ in "alice" }
        XCTAssertEqual(records.first?.activity.ports.value?.summary, web.summary)
    }
}
