import XCTest
@testable import RunvitraCore

final class FormatTests: XCTestCase {
    func testBytes() {
        XCTAssertEqual(Format.bytes(UInt64(0)), "0 B")
        XCTAssertEqual(Format.bytes(UInt64(1023)), "1023 B")
        XCTAssertEqual(Format.bytes(UInt64(1536)), "1.50 KB")
        XCTAssertEqual(Format.bytes(UInt64(150 * 1024 * 1024)), "150 MB")
        XCTAssertEqual(Format.bytes(UInt64(16) * 1_073_741_824), "16.0 GB")
    }

    func testDecimalBytes() {
        XCTAssertEqual(Format.decimalBytes(500_000_000_000), "500 GB")
        XCTAssertEqual(Format.decimalBytes(1_500_000), "1.5 MB")
    }

    func testRates() {
        XCTAssertEqual(Format.byteRate(0), "0 B/s")
        XCTAssertEqual(Format.byteRate(2048), "2.0 KB/s")
        XCTAssertEqual(Format.bitRate(125_000), "1.0 Mbps")
        XCTAssertEqual(Format.bitRate(10), "80 bps")
    }

    func testEnergyAlwaysUsesWattHours() {
        XCTAssertEqual(Format.energy(joules: 0), "0 Wh")
        XCTAssertEqual(Format.energy(joules: 1e-9), "<0.000001 Wh")
        XCTAssertEqual(Format.energy(joules: 0.001), "<0.000001 Wh")
        XCTAssertEqual(Format.energy(joules: 0.0036), "0.000001 Wh")
        XCTAssertEqual(Format.energy(joules: 1), "0.000278 Wh")
        XCTAssertEqual(Format.energy(joules: 18), "0.0050 Wh")
        XCTAssertEqual(Format.energy(joules: 45), "0.0125 Wh")
        XCTAssertEqual(Format.energy(joules: 900), "0.2500 Wh")
        XCTAssertEqual(Format.energy(joules: 901), "0.250278 Wh") // 1 J increments remain distinct
        XCTAssertEqual(Format.energy(joules: 1000), "0.277778 Wh")
        XCTAssertEqual(Format.energy(joules: 3600), "1.0000 Wh")
        XCTAssertEqual(Format.energy(joules: 36_000), "10.0000 Wh")
        XCTAssertEqual(Format.energy(joules: -1), "—")
        XCTAssertEqual(Format.energy(joules: .nan), "—")
        XCTAssertEqual(Format.energy(joules: .infinity), "—")
    }

    func testPercentAndDuration() {
        XCTAssertEqual(Format.percent(12.345), "12.3%")
        XCTAssertEqual(Format.duration(3723), "1:02:03")
        XCTAssertEqual(Format.duration(90061), "1 天 1:01:01")
        XCTAssertEqual(Format.latency(0.0005), "0.50 ms")
    }
}

final class CSVTests: XCTestCase {
    func testEscaping() {
        XCTAssertEqual(CSVWriter.escape("plain"), "plain")
        XCTAssertEqual(CSVWriter.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(CSVWriter.escape("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CSVWriter.escape("line\nbreak"), "\"line\nbreak\"")
    }

    func testFormulaNeutralization() {
        XCTAssertEqual(CSVWriter.neutralizeFormula("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVWriter.neutralizeFormula("-12.5"), "-12.5")
        XCTAssertEqual(CSVWriter.neutralizeFormula("@cmd"), "'@cmd")
    }

    func testExportUsesStatusTokens() {
        let records = [
            Fixtures.record(pid: 7, name: "evil,=name", path: "/usr/local/bin/x", cpu: .value(200)),
            Fixtures.record(pid: 8, uid: 0, user: "root", path: "/usr/local/bin/y", cpu: .denied, memory: .denied),
        ]
        let sections = ProcessGrouper.group(records: records, apps: [])
        let csv = ProcessCSVExporter.export(sections: sections, cpuMode: .totalCapacity, logicalCores: 8, includeBOM: false)
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix("name,pid,ppid,user"))
        XCTAssertTrue(lines[1].hasPrefix("\"evil,=name\",7,"))
        XCTAssertTrue(lines[1].contains(",25.00,totalCapacity,"))
        XCTAssertTrue(lines[1].contains(",unsupported,unsupported,unsupported,unsupported,unsupported,"))
        let header = lines[0].components(separatedBy: ",")
        XCTAssertEqual(header.count, ProcessCSVExporter.header.count)
        XCTAssertEqual(lines[1].components(separatedBy: ",").count, header.count + 1) // 名称里有一个逗号
        XCTAssertTrue(header.contains("network_sent_total_bytes"))
        XCTAssertTrue(lines[2].contains(",denied,totalCapacity,"))
        XCTAssertTrue(ProcessCSVExporter.export(sections: sections, cpuMode: .perCore, logicalCores: 8).hasPrefix("\u{FEFF}"))
    }
}

final class LaunchctlParserTests: XCTestCase {
    func testParseList() {
        let out = "PID\tStatus\tLabel\n123\t0\tcom.example.agent\n-\t78\tcom.example.other\n-\t-9\tcom.example.killed\n"
        let r = LaunchctlParser.parseList(out)
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[0], LaunchdServiceStatus(label: "com.example.agent", pid: 123, lastExitStatus: 0))
        XCTAssertEqual(r[1].pid, nil)
        XCTAssertEqual(r[1].statusDescription, "已停止（退出码 78）")
        XCTAssertEqual(r[2].statusDescription, "已停止（被信号 9 终止）")
        XCTAssertEqual(r[0].statusDescription, "运行中（PID 123）")
    }

    func testParsePrintServicesBlock() {
        let out = """
        gui/501 = {
        \ttype = login
        \tsubdomains = {
        \t\tpid/123
        \t}
        \tservices = {
        \t\t     420      - \tcom.apple.cfprefsd.xpc.agent
        \t\t       0     78 \tcom.example.failed
        \t\t       0      - \tcom.example.idle
        \t\t       -      - \tcom.example.dash
        \t}
        \tunmanaged processes = {
        \t\tcom.apple.xpc.launchd.unmanaged.loginwindow.123 = {
        \t\t\tactive count = 2
        \t\t}
        \t}
        }
        """
        let r = LaunchctlParser.parsePrintServices(out)
        XCTAssertEqual(r.map(\.label), ["com.apple.cfprefsd.xpc.agent", "com.example.failed", "com.example.idle", "com.example.dash"])
        XCTAssertEqual(r[0].pid, 420)
        XCTAssertNil(r[0].lastExitStatus)
        XCTAssertNil(r[1].pid)
        XCTAssertEqual(r[1].lastExitStatus, 78)
        XCTAssertFalse(r[2].isRunning)
    }

    func testParseDisabled() {
        let out = """
        disabled services = {
        \t"com.apple.ftpd" => disabled
        \t"com.openssh.sshd" => enabled
        \t"com.old.style" => true
        }

        login item associations = {
        \t"com.docker.helper" => com.docker.docker
        }
        """
        let r = LaunchctlParser.parseDisabled(out)
        XCTAssertEqual(r, ["com.apple.ftpd": true, "com.openssh.sshd": false, "com.old.style": true])
    }

    func testJobDefinitionFromPlist() {
        let plist: [String: Any] = [
            "Label": "com.example.agent",
            "ProgramArguments": ["/Applications/Example.app/Contents/MacOS/agent", "--flag"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "StartInterval": 300,
            "AssociatedBundleIdentifiers": "com.example.app",
        ]
        let job = LaunchdJobDefinition(plist: plist)!
        XCTAssertEqual(job.executablePath, "/Applications/Example.app/Contents/MacOS/agent")
        XCTAssertTrue(job.keepAlive)
        XCTAssertEqual(job.associatedBundleIdentifiers, ["com.example.app"])
        XCTAssertEqual(job.triggerDescription, "加载时运行、保持运行、每 300 秒")
        XCTAssertNil(LaunchdJobDefinition(plist: ["Program": "/bin/true"]))
        XCTAssertEqual(LaunchdJobDefinition(plist: ["Label": "x", "Program": "/bin/true"])?.triggerDescription, "按需启动")
    }

    func testPlistDataRoundTrip() throws {
        let dict: [String: Any] = ["Label": "com.x", "Program": "/bin/echo", "Disabled": true]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        let job = LaunchdJobDefinition(plist: parsed ?? [:])
        XCTAssertEqual(job?.disabledKey, true)
        XCTAssertEqual(job?.program, "/bin/echo")
    }
}

final class SafetyTests: XCTestCase {
    let target = ProcessIdentity(pid: 500, startMicroseconds: 42)

    func testProceedOnlyWhenIdentityMatches() {
        XCTAssertEqual(TerminationGuard.check(target: target, name: "x", current: .found(target), ownPID: 1), .proceed)
        XCTAssertEqual(TerminationGuard.check(target: target, name: "x", current: .found(ProcessIdentity(pid: 500, startMicroseconds: 43)), ownPID: 1), .identityChanged)
        XCTAssertEqual(TerminationGuard.check(target: target, name: "x", current: .notFound, ownPID: 1), .targetExited)
        XCTAssertEqual(TerminationGuard.check(target: target, name: "x", current: .failed("EPERM"), ownPID: 1), .cannotVerify("EPERM"))
    }

    func testBlockedTargets() {
        XCTAssertEqual(TerminationGuard.protection(pid: 0, name: "kernel_task", ownPID: 9), .blocked("PID 0 是内核，不能结束。"))
        if case .blocked = TerminationGuard.protection(pid: 1, name: "launchd", ownPID: 9) {} else { XCTFail() }
        if case .blocked = TerminationGuard.protection(pid: 9, name: "Runvitra", ownPID: 9) {} else { XCTFail() }
        if case .critical = TerminationGuard.protection(pid: 300, name: "WindowServer", ownPID: 9) {} else { XCTFail() }
        XCTAssertEqual(TerminationGuard.protection(pid: 300, name: "Safari", ownPID: 9), .normal)
        let self_ = ProcessIdentity(pid: 9, startMicroseconds: 1)
        if case .blocked = TerminationGuard.check(target: self_, name: "Runvitra", current: .found(self_), ownPID: 9) {} else { XCTFail() }
    }

    func testPriorityPolicy() {
        XCTAssertEqual(PriorityPolicy.decide(currentNice: 0, targetNice: 10, processUID: 501, currentUID: 501, pid: 100, ownPID: 9), .allowed)
        XCTAssertEqual(PriorityPolicy.decide(currentNice: 10, targetNice: 0, processUID: 501, currentUID: 501, pid: 100, ownPID: 9), .requiresAdministrator)
        XCTAssertEqual(PriorityPolicy.decide(currentNice: 0, targetNice: 0, processUID: 501, currentUID: 501, pid: 100, ownPID: 9), .unchanged)
        XCTAssertEqual(PriorityPolicy.decide(currentNice: 0, targetNice: 10, processUID: 0, currentUID: 501, pid: 100, ownPID: 9), .notOwner)
        if case .blocked = PriorityPolicy.decide(currentNice: 0, targetNice: 10, processUID: 0, currentUID: 0, pid: 1, ownPID: 9) {} else { XCTFail() }
        XCTAssertEqual(PriorityLevel.nearest(toNice: 4), .normal)
        XCTAssertEqual(PriorityLevel.nearest(toNice: 15), .belowNormal)
        XCTAssertEqual(PriorityLevel.nearest(toNice: -20), .high)
    }

    func testTokenizer() throws {
        XCTAssertEqual(try ArgumentTokenizer.tokenize(""), [])
        XCTAssertEqual(try ArgumentTokenizer.tokenize("  -a   b  "), ["-a", "b"])
        XCTAssertEqual(try ArgumentTokenizer.tokenize("--name \"hello world\" 'it''s'"), ["--name", "hello world", "its"])
        XCTAssertEqual(try ArgumentTokenizer.tokenize("a\\ b"), ["a b"])
        XCTAssertEqual(try ArgumentTokenizer.tokenize("\"say \\\"hi\\\"\""), ["say \"hi\""])
        XCTAssertEqual(try ArgumentTokenizer.tokenize("'$HOME' ~ *.txt"), ["$HOME", "~", "*.txt"], "no shell expansion")
        XCTAssertEqual(try ArgumentTokenizer.tokenize("a; rm -rf x"), ["a;", "rm", "-rf", "x"], "no command separators")
        XCTAssertEqual(try ArgumentTokenizer.tokenize("\"\""), [""], "empty quoted argument kept")
        XCTAssertThrowsError(try ArgumentTokenizer.tokenize("\"open")) { e in
            XCTAssertEqual(e as? ArgumentTokenizer.TokenizeError, .unterminatedQuote("\""))
        }
        XCTAssertThrowsError(try ArgumentTokenizer.tokenize("trailing\\"))
    }
}

final class UserAggregationTests: XCTestCase {
    func testClassifiesAccounts() {
        let records = [
            Fixtures.record(pid: 10, uid: 501, user: "alice", cpu: .value(10), memory: .value(100)),
            Fixtures.record(pid: 11, uid: 501, user: "alice", cpu: .value(5), memory: .value(50)),
            Fixtures.record(pid: 20, uid: 0, user: "root", cpu: .denied, memory: .denied),
            Fixtures.record(pid: 30, uid: 88, user: "_windowserver", cpu: .denied, memory: .denied),
            Fixtures.record(pid: 40, uid: 502, user: "bob", cpu: .value(1), memory: .value(1)),
        ]
        let sessions = [
            LoginSession(user: "alice", terminal: "console", host: nil, loginTime: Date(timeIntervalSince1970: 1), pid: 1),
            LoginSession(user: "carol", terminal: "ttys001", host: "10.0.0.2", loginTime: Date(timeIntervalSince1970: 2), pid: 2),
        ]
        let uids = ["alice": UInt32(501), "bob": 502, "carol": 503, "root": 0]
        let s = UserAggregator.summarize(records: records, sessions: sessions, consoleUID: 501, uidForName: { uids[$0] }, fullName: { $0 == 501 ? "Alice A" : nil })
        XCTAssertEqual(s.first?.name, "alice")
        XCTAssertEqual(s.first?.kind, .consoleUser)
        XCTAssertEqual(s.first?.fullName, "Alice A")
        XCTAssertEqual(s.first?.cpuCorePercent.total, .value(15))
        XCTAssertEqual(s.first?.processCount, 2)
        let carol = s.first { $0.name == "carol" }
        XCTAssertEqual(carol?.kind, .loggedIn)
        XCTAssertEqual(carol?.processCount, 0)
        XCTAssertEqual(carol?.sessions.first?.kindLabel, "远程（10.0.0.2）")
        XCTAssertEqual(s.first { $0.name == "root" }?.kind, .systemAccount)
        XCTAssertEqual(s.first { $0.name == "root" }?.deniedProcessCount, 1)
        XCTAssertEqual(s.first { $0.name == "_windowserver" }?.kind, .systemAccount)
        XCTAssertEqual(s.first { $0.name == "bob" }?.kind, .regularWithoutSession)
        XCTAssertTrue(s.prefix(2).allSatisfy { $0.kind.isLoggedIn })
    }
}
