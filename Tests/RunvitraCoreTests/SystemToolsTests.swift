import XCTest
@testable import RunvitraCore

final class TopParserTests: XCTestCase {
    /// 取自 macOS 15.8 上 `top -l 2 -s 1 -stats pid,cpu,time,mem,cmprs,ports,threads,power,uid,state` 的真实输出（节选）。
    let twoSamples = """
    Processes: 420 total, 2 running, 1 stuck, 417 sleeping, 1465 threads
    2026/12/11 06:20:00
    PID   %CPU TIME     MEM    CMPRS #PORTS #TH   POWER
    157   0.0  00:12.50 5100K  48K   140    5     0.0
    1085  0.0  00:00.50 80M    0B    78     19    0.0
    Processes: 420 total, 2 running, 1 stuck, 417 sleeping, 1465 threads
    2026/12/11 06:20:01
    Load Avg: 35.20, 15.00, 5.95
    PhysMem: 7063M used (732M wired, 29M compressor), 86M unused.
    PID   %CPU TIME     MEM    CMPRS #PORTS #TH   POWER
    157   23.0 00:12.73 5137K  48K   144+   5     23.0
    1085  15.5 00:00.66 82M+   0B    80+    19    15.9
    91    4.6  00:02.81 4481K  784K- 76-    7     4.6
    1130  3.5  1:02:03  3313K+ 0B    21+    1/1   3.5
    0     0.7  00:02.78 224K   0B    0      166/3 0.0
    """

    func testParsesLastSample() throws {
        let t = try XCTUnwrap(TopParser.parse(twoSamples))
        XCTAssertEqual(t.count, 5)
        let a = try XCTUnwrap(t[157])
        XCTAssertEqual(a.cpuPercent, 23.0)
        XCTAssertEqual(a.cpuTimeSeconds ?? 0, 12.73, accuracy: 0.001)
        XCTAssertEqual(a.memoryBytes, 5137 * 1024)
        XCTAssertEqual(a.compressedBytes, 48 * 1024)
        XCTAssertEqual(a.ports, 144)
        XCTAssertEqual(a.threads, 5)
        XCTAssertEqual(a.power, 23.0)
        XCTAssertNil(a.purgeableBytes)
    }

    func testStripsChangeMarkersAndRunningThreads() throws {
        let t = try XCTUnwrap(TopParser.parse(twoSamples))
        XCTAssertEqual(t[1085]?.memoryBytes, 82 * 1024 * 1024)
        XCTAssertEqual(t[91]?.compressedBytes, 784 * 1024)
        XCTAssertEqual(t[91]?.ports, 76)
        XCTAssertEqual(t[1130]?.threads, 1)
        XCTAssertEqual(t[0]?.threads, 166)
        XCTAssertEqual(t[1130]?.cpuTimeSeconds ?? 0, 3723, accuracy: 0.001)
    }

    func testSingleSampleHasNoCPUPercent() throws {
        let one = """
        PID   %CPU TIME     MEM    CMPRS PURG #PORTS #TH   POWER
        42    99.0 00:01.00 1G     0B    16K  10     2     0.0
        """
        let t = try XCTUnwrap(TopParser.parse(one))
        XCTAssertNil(t[42]?.cpuPercent)
        XCTAssertNil(t[42]?.power, "a single sample has no POWER interval")
        XCTAssertEqual(t[42]?.memoryBytes, 1024 * 1024 * 1024)
        XCTAssertEqual(t[42]?.purgeableBytes, 16 * 1024)
        XCTAssertEqual(TopParser.arguments(keys: ["pid"], samples: 1), ["-l", "1", "-stats", "pid"])
    }

    func testStreamSampleRetainsCPUAndPowerAfterBaseline() throws {
        let laterSample = """
        PID   %CPU TIME     MEM    CMPRS PURG #PORTS #TH   POWER
        42    12.5 00:01.25 1G     0B    16K  10     2     13.5
        """
        let table = try XCTUnwrap(TopParser.parse(laterSample, hasPreviousSample: true))
        XCTAssertEqual(table[42]?.cpuPercent, 12.5)
        XCTAssertEqual(table[42]?.power, 13.5)
        XCTAssertEqual(table[42]?.memoryBytes, 1024 * 1024 * 1024)
    }

    func testCPUFromTimeDeltaBetweenSingleSamples() {
        var tracker = TopCPUTracker()
        var first: [Int32: TopProcessStats] = [1: TopProcessStats(cpuTimeSeconds: 100), 2: TopProcessStats(cpuTimeSeconds: 50)]
        tracker.fill(&first, at: 10)
        XCTAssertNil(first[1]?.cpuPercent, "no previous run yet")

        var second: [Int32: TopProcessStats] = [
            1: TopProcessStats(cpuTimeSeconds: 103),   // 3 s of CPU in 6 s = 50%
            2: TopProcessStats(cpuTimeSeconds: 1),     // PID reused (TIME went down): not computed
            3: TopProcessStats(cpuTimeSeconds: 9),     // new process: no baseline
            4: TopProcessStats(cpuPercent: 7, cpuTimeSeconds: 2),  // a two-sample run's own %CPU is kept
        ]
        tracker.fill(&second, at: 16)
        XCTAssertEqual(second[1]?.cpuPercent ?? -1, 50, accuracy: 0.001)
        XCTAssertNil(second[2]?.cpuPercent)
        XCTAssertNil(second[3]?.cpuPercent)
        XCTAssertEqual(second[4]?.cpuPercent, 7)
    }

    func testUnrecognisedOutput() {
        XCTAssertNil(TopParser.parse("invalid argument -stats: purg\nusage: top ..."))
        XCTAssertNil(TopParser.parse(""))
    }

    func testByteAndTimeParsing() {
        XCTAssertEqual(TopParser.parseBytes("0B"), 0)
        XCTAssertEqual(TopParser.parseBytes("1.5G"), UInt64(1.5 * 1024 * 1024 * 1024))
        XCTAssertNil(TopParser.parseBytes("abc"))
        XCTAssertNil(TopParser.parseBytes("-5K"))
        XCTAssertEqual(TopParser.parseTime("00:00.03") ?? 0, 0.03, accuracy: 0.0001)
        XCTAssertNil(TopParser.parseTime("12"))
    }
}

final class TopMergeTests: XCTestCase {
    private func record(pid: Int32, denied: Bool) -> ProcessRecord {
        ProcessRecord(
            identity: ProcessIdentity(pid: pid, startMicroseconds: 1),
            parentPID: 1, uid: denied ? 0 : 501, userName: denied ? "root" : "me", name: "p\(pid)",
            executablePath: nil, architecture: .appleSilicon, runState: .running, nice: 0,
            cpuCorePercent: denied ? .denied : .value(1),
            cpuTimeTotal: denied ? .denied : .value(2),
            memoryFootprint: denied ? .denied : .value(3),
            residentMemory: denied ? .denied : .value(4),
            diskReadRate: .pending, diskWriteRate: .pending, diskReadTotal: .denied, diskWriteTotal: .denied,
            threadCount: denied ? .denied : .value(5)
        )
    }

    func testFillsOnlyDeniedFieldsAndRecordsSource() {
        var records = [record(pid: 10, denied: false), record(pid: 20, denied: true), record(pid: 30, denied: true)]
        let stats: [Int32: TopProcessStats] = [
            10: TopProcessStats(cpuPercent: 50, cpuTimeSeconds: 9, memoryBytes: 900, compressedBytes: 7, ports: 33, threads: 9, power: 1.5),
            20: TopProcessStats(cpuPercent: 12, cpuTimeSeconds: 60, memoryBytes: 2048, compressedBytes: 0, ports: 140, threads: 4, power: 0),
        ]
        TopMerge.apply(stats, status: .measured, to: &records)

        // 自己的进程：libproc 的值不被覆盖，只补上 top 独有的列。
        XCTAssertEqual(records[0].cpuCorePercent.value, 1)
        XCTAssertEqual(records[0].memoryFootprint.value, 3)
        XCTAssertTrue(records[0].topFilledFields.isEmpty)
        XCTAssertEqual(records[0].activity.compressedMemory.value, 7)
        XCTAssertEqual(records[0].activity.machPorts.value, 33)

        // 其他用户的进程：无权限的列由 top 补上并记下来源。
        XCTAssertEqual(records[1].cpuCorePercent.value, 12)
        XCTAssertEqual(records[1].cpuTimeTotal.value, 60)
        XCTAssertEqual(records[1].memoryFootprint.value, 2048)
        XCTAssertEqual(records[1].threadCount.value, 4)
        XCTAssertEqual(records[1].topFilledFields, [.cpu, .cpuTime, .memory, .threads])
        XCTAssertEqual(records[1].activity.compressedMemory.value, 0, "真实的 0 不能变成「不支持」")
        XCTAssertEqual(records[1].residentMemory.status, .denied, "top 不提供实际内存，保持无权限")

        // top 采样之后才出现的进程：等待首次采样，原有状态不变。
        XCTAssertEqual(records[2].activity.machPorts.status, .pending)
        XCTAssertEqual(records[2].cpuCorePercent.status, .denied)
        XCTAssertEqual(records[2].activity.purgeableMemory.status, .pending)
    }

    func testStreamCPUIsIndependentOfDeliveryTime() throws {
        let later = "PID %CPU TIME POWER\n20 37.5 00:04.11 16.0\n"
        let stats = try XCTUnwrap(TopParser.parse(later, hasPreviousSample: true, includePower: false))
        XCTAssertEqual(stats[20]?.cpuPercent, 37.5)
        XCTAssertNil(stats[20]?.power)
    }

    func testTopTimeCountedOnceAndNeverInheritedAcrossIdentities() {
        var tracker = TopTimeDeltas()
        func tick(_ time: Double, _ seconds: Double, _ start: UInt64 = 1, _ percent: Double? = nil) -> ProcessRecord {
            var rows = [record(pid: 20, denied: true)]
            rows[0].identity = ProcessIdentity(pid: 20, startMicroseconds: start)
            TopMerge.apply([20: TopProcessStats(cpuPercent: percent, cpuTimeSeconds: seconds)], status: .measured, to: &rows)
            tracker.apply(to: &rows, sampleTime: time)
            return rows[0]
        }
        XCTAssertNil(tick(1, 52).cpuDeltaNanos)
        let native = tick(7, 52.37, 1, 6.2)
        XCTAssertEqual(native.cpuDeltaNanos, 370_000_000)
        XCTAssertEqual(native.cpuCorePercent.value, 6.2)
        XCTAssertNil(tick(7, 52.37).cpuDeltaNanos)
        let fallback = tick(13, 55.37)
        XCTAssertEqual(fallback.cpuCorePercent.value, 50)
        XCTAssertEqual(fallback.cpuDeltaNanos, 3_000_000_000)
        XCTAssertEqual(tick(13, 55.37).cpuCorePercent.value, 50)
        XCTAssertNil(tick(19, 66, 2).cpuDeltaNanos)
        XCTAssertNil(tick(25, 6, 2).cpuDeltaNanos)
        var rows = [record(pid: 20, denied: true)]
        TopMerge.apply([20: TopProcessStats(cpuTimeSeconds: 80, memoryBytes: 999)], status: .measured,
                       to: &rows, sampledAt: Date(timeIntervalSince1970: 0))
        XCTAssertNil(rows[0].memoryFootprint.value)
        XCTAssertTrue(rows[0].topFilledFields.isEmpty)
    }

    func testWithoutTopData() {
        var records = [record(pid: 10, denied: true)]
        TopMerge.apply(nil, status: .pending, to: &records)
        XCTAssertEqual(records[0].activity.compressedMemory.status, .pending)
        TopMerge.apply(nil, status: .unsupported, to: &records)
        XCTAssertEqual(records[0].activity.machPorts.status, .unsupported)
        XCTAssertEqual(records[0].cpuCorePercent.status, .denied)
    }

    func testCPUPercentMissingInSingleSampleKeepsDenied() {
        var records = [record(pid: 20, denied: true)]
        TopMerge.apply([20: TopProcessStats(cpuPercent: nil, memoryBytes: 10)], status: .measured, to: &records)
        XCTAssertEqual(records[0].cpuCorePercent.status, .denied)
        XCTAssertEqual(records[0].memoryFootprint.value, 10)
        XCTAssertEqual(records[0].topFilledFields, [.memory])
    }
}

final class PrivilegedCommandTests: XCTestCase {
    func testShellQuoting() {
        XCTAssertEqual(ShellQuoting.quote("a b"), "'a b'")
        XCTAssertEqual(ShellQuoting.quote("it's"), "'it'\\''s'")
        XCTAssertEqual(ShellQuoting.quote("$(rm -rf ~); `x`"), "'$(rm -rf ~); `x`'")
        XCTAssertEqual(ShellQuoting.appleScriptString("say \"hi\" \\ ok"), "\"say \\\"hi\\\" \\\\ ok\"")
    }

    func testSpindumpCommand() {
        let c = PrivilegedCommand.spindump(pid: 123, duration: 5, output: "/Users/me/Desktop/a b's.txt", ownerUID: 501)
        XCTAssertEqual(c.steps[0], ["/usr/sbin/spindump", "123", "5", "10", "-o", "/Users/me/Desktop/a b's.txt"])
        XCTAssertEqual(c.shellScript, "'/usr/sbin/spindump' '123' '5' '10' '-o' '/Users/me/Desktop/a b'\\''s.txt' && '/usr/sbin/chown' '501' '/Users/me/Desktop/a b'\\''s.txt'")
        XCTAssertTrue(c.appleScript.hasPrefix("do shell script \"'/usr/sbin/spindump'"))
        XCTAssertTrue(c.appleScript.hasSuffix("\" with administrator privileges"))
        XCTAssertEqual(PrivilegedCommand.spindump(pid: nil, duration: 999, output: "/tmp/x", ownerUID: 0).steps[0][1...2], ["-noTarget", "60"])
    }

    func testSysdiagnoseCommand() {
        let c = PrivilegedCommand.sysdiagnose(directory: "/Users/me/Desktop", archiveName: "sysdiagnose_x", ownerUID: 501)
        XCTAssertEqual(c.outputPath, "/Users/me/Desktop/sysdiagnose_x.tar.gz")
        XCTAssertEqual(c.steps[0], ["/usr/bin/sysdiagnose", "-u", "-b", "-f", "/Users/me/Desktop", "-A", "sysdiagnose_x"])
        XCTAssertEqual(c.steps[1], ["/usr/sbin/chown", "501", "/Users/me/Desktop/sysdiagnose_x.tar.gz"])
    }
}

final class NettopPacketTests: XCTestCase {
    func testParsesSelectedColumnsWithPackets() throws {
        // 真实输出：`nettop -P -L 1 -x -n -J bytes_in,bytes_out,packets_in,packets_out`
        let text = """
        ,packets_in,bytes_in,packets_out,bytes_out,
        launchd.1,0,0,0,0,
        syslogd.116,0,0,19,3500,
        trustd.157,66,46646,74,11151,
        mDNSResponder.176,239,71219,238,72521,
        """
        let parsed = try XCTUnwrap(NettopParser.parse(text))
        XCTAssertEqual(parsed[157], .init(bytesIn: 46646, bytesOut: 11151, packetsIn: 66, packetsOut: 74))
        XCTAssertEqual(parsed[116], .init(bytesIn: 0, bytesOut: 3500, packetsIn: 0, packetsOut: 19))
        XCTAssertEqual(parsed[1]?.packetsIn, 0)
    }

    func testDefaultFormatHasPacketsToo() throws {
        let text = """
        time,,interface,state,packets_in,bytes_in,packets_out,bytes_out,rx_dupe,rx_ooo,re-tx,rtt_avg,rcvsize,tx_win,tc_class,tc_mgt,cc_algo,P,C,R,W,arch,
        06:20:05.526373,syslogd.116,,,0,0,19,3500,0,0,0,,,,,,,,,,,,
        """
        let parsed = try XCTUnwrap(NettopParser.parse(text))
        XCTAssertEqual(parsed[116], .init(bytesIn: 0, bytesOut: 3500, packetsIn: 0, packetsOut: 19))
    }
}

final class RecentAppsTests: XCTestCase {
    private func app(_ id: String, pid: Int32, regular: Bool = true) -> AppDescriptor {
        AppDescriptor(pid: pid, bundleIdentifier: id, name: id.capitalized, bundlePath: "/Applications/\(id).app", executablePath: nil, isRegular: regular)
    }

    func testRecordsLaunchesAndExpiresAfterTwelveHours() {
        var db = HistoryDatabase(createdAt: Date(timeIntervalSince1970: 0))
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        db.observeApps([app("mail", pid: 10), app("agent", pid: 11, regular: false)], at: t0)
        db.observeApps([app("mail", pid: 10)], at: t0.addingTimeInterval(60))
        // 退出后重新打开：PID 变化算一次启动。
        db.observeApps([app("mail", pid: 99), app("notes", pid: 12)], at: t0.addingTimeInterval(3600))

        var recent = db.recentApps(now: t0.addingTimeInterval(3600))
        XCTAssertEqual(Set(recent.map(\.key)), ["app:notes", "app:mail"])
        let mail = recent.first { $0.key == "app:mail" }
        XCTAssertEqual(mail?.launches, 2)
        XCTAssertEqual(mail?.firstSeen, t0)
        XCTAssertNil(recent.first { $0.key == "app:agent" }, "没有程序坞图标的进程不算应用")

        // 12 小时后 mail 和 notes 都还在窗口内的最后一刻；再过 1 秒就过期。
        recent = db.recentApps(now: t0.addingTimeInterval(3600 + 12 * 3600))
        XCTAssertEqual(recent.count, 2)
        recent = db.recentApps(now: t0.addingTimeInterval(3601 + 12 * 3600))
        XCTAssertTrue(recent.isEmpty)
    }

    func testOldFilesWithoutRecentAppsStillDecode() throws {
        let db = HistoryDatabase(createdAt: Date(timeIntervalSince1970: 0))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(db)) as! [String: Any]
        json.removeValue(forKey: "recentApps")
        let decoded = try JSONDecoder().decode(HistoryDatabase.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.recentApps)
        XCTAssertTrue(decoded.recentApps(now: Date()).isEmpty)
    }

    func testRecentAppsFilterUsesRunningAppPIDs() {
        let r = ProcessRecord(
            identity: ProcessIdentity(pid: 10, startMicroseconds: 1), parentPID: 1, uid: 501, userName: "me", name: "Mail",
            executablePath: nil, architecture: .appleSilicon, runState: .running, nice: 0,
            cpuCorePercent: .value(0), cpuTimeTotal: .value(0), memoryFootprint: .value(0), residentMemory: .value(0),
            diskReadRate: .value(0), diskWriteRate: .value(0), diskReadTotal: .value(0), diskWriteTotal: .value(0), threadCount: .value(1)
        )
        XCTAssertTrue(ProcessViewFilter.recentApps.includes(r, currentUID: 501, selected: [], appPIDs: [10]))
        XCTAssertFalse(ProcessViewFilter.recentApps.includes(r, currentUID: 501, selected: [], appPIDs: [11]))
    }
}
