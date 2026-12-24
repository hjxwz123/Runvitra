import XCTest
@testable import RunvitraCore

final class SMCValueTests: XCTestCase {
    func testDecodeTypes() {
        XCTAssertEqual(SMCValue.decode(type: "fpe2", bytes: [0x1f, 0x40]), 2000)   // 8000 / 4
        XCTAssertEqual(SMCValue.decode(type: "sp78", bytes: [0x2d, 0x80]), 45.5)
        XCTAssertEqual(SMCValue.decode(type: "sp78", bytes: [0xff, 0x00]), -1)
        XCTAssertEqual(SMCValue.decode(type: "ui8 ", bytes: [2]), 2)
        XCTAssertEqual(SMCValue.decode(type: "ui16", bytes: [0x01, 0x02]), 258)
        XCTAssertEqual(SMCValue.decode(type: "ui32", bytes: [0, 0, 1, 0]), 256)
        let bits = Float(1234.5).bitPattern
        let le = [UInt8(bits & 0xff), UInt8(bits >> 8 & 0xff), UInt8(bits >> 16 & 0xff), UInt8(bits >> 24 & 0xff)]
        XCTAssertEqual(SMCValue.decode(type: "flt ", bytes: le), 1234.5)
        XCTAssertNil(SMCValue.decode(type: "ch8*", bytes: [1, 2, 3]))
        XCTAssertNil(SMCValue.decode(type: "fpe2", bytes: [1]))
    }

    func testEncodeRoundTrip() {
        for rpm in [0, 1200, 2400, 5927] {
            XCTAssertEqual(SMCValue.decode(type: "flt ", bytes: SMCValue.encodeRPM(rpm, type: "flt ")!), Double(rpm))
            XCTAssertEqual(SMCValue.decode(type: "fpe2", bytes: SMCValue.encodeRPM(rpm, type: "fpe2")!), Double(rpm))
        }
        XCTAssertNil(SMCValue.encodeRPM(1000, type: "sp78"))
        XCTAssertEqual(SMCValue.encodeUInt16(0x0102), [1, 2])
    }

    func testTemperatureSummary() {
        let t = TemperatureSummary.make([0, 41, 55, 200, 47])!
        XCTAssertEqual(t.sensorCount, 3)
        XCTAssertEqual(t.maximum, 55)
        XCTAssertEqual(t.average, 47.666, accuracy: 0.01)
        XCTAssertNil(TemperatureSummary.make([0, -3, 300]))
        XCTAssertTrue(FanReader.isTemperatureKey("Tp09", type: "flt "))
        XCTAssertTrue(FanReader.isTemperatureKey("TC0P", type: "sp78"))
        XCTAssertFalse(FanReader.isTemperatureKey("F0Ac", type: "flt "))
        XCTAssertFalse(FanReader.isTemperatureKey("TB0T", type: "ui8 "))
    }

    func testMac159LiveTemperatureKeysExcludePeakReadings() throws {
        let keys = try XCTUnwrap(FanReader.liveTemperatureKeys(forModel: "Mac15,9"))
        XCTAssertEqual(Set(keys).count, 30)
        XCTAssertTrue(Set(["Tp0V", "Te05", "Tf24"]).isSubset(of: keys))
        XCTAssertTrue(Set(keys).isDisjoint(with: ["Tf06", "Tf16", "Tf26", "Tf36", "Tf46"]))
        XCTAssertNil(FanReader.liveTemperatureKeys(forModel: "Mac15,7"))
    }
}

/// 模拟 SMC：键 → (类型, 字节)。
private struct FakeSMC {
    var keys: [String: (String, [UInt8])] = [:]

    mutating func float(_ key: String, _ v: Double) { keys[key] = ("flt ", SMCValue.encodeRPM(Int(v), type: "flt ")!) }
    mutating func fpe2(_ key: String, _ v: Int) { keys[key] = ("fpe2", SMCValue.encodeRPM(v, type: "fpe2")!) }
    mutating func ui8(_ key: String, _ v: UInt8) { keys[key] = ("ui8 ", [v]) }
    mutating func ui16(_ key: String, _ v: UInt16) { keys[key] = ("ui16", SMCValue.encodeUInt16(v)) }

    var read: FanReader.KeyRead {
        let k = keys
        return { key in k[key].map { (type: $0.0, bytes: $0.1) } }
    }

    /// Apple 芯片风格：flt 类型、每个风扇有 Md 键、有 Ftst。
    static func appleSilicon(fans: Int, manual: Set<Int> = []) -> FakeSMC {
        var s = FakeSMC()
        s.ui8("FNum", UInt8(fans))
        for i in 0..<fans {
            s.float("F\(i)Ac", 1350)
            s.float("F\(i)Mn", 1200)
            s.float("F\(i)Mx", 5779)
            s.float("F\(i)Tg", 1200)
            s.ui8("F\(i)Md", manual.contains(i) ? 1 : 0)
        }
        s.ui8("Ftst", 0)
        return s
    }

    /// 较新的 Apple 芯片机型：模式键是小写的 `F<n>md`，没有 Ftst（可以直接写模式键）。
    static func appleSiliconLowercase(fans: Int, manual: Set<Int> = []) -> FakeSMC {
        var s = FakeSMC()
        s.ui8("FNum", UInt8(fans))
        for i in 0..<fans {
            s.float("F\(i)Ac", 1400)
            s.float("F\(i)Mn", 1000)
            s.float("F\(i)Mx", 6000)
            s.float("F\(i)Tg", 1000)
            s.ui8("F\(i)md", manual.contains(i) ? 1 : 0)
        }
        return s
    }

    /// 旧款 Intel 风格：fpe2 类型、没有 Md 键，用 FS! 位图。
    static func intelLegacy(fans: Int, mask: UInt16 = 0) -> FakeSMC {
        var s = FakeSMC()
        s.ui8("FNum", UInt8(fans))
        for i in 0..<fans {
            s.fpe2("F\(i)Ac", 2160)
            s.fpe2("F\(i)Mn", 2000)
            s.fpe2("F\(i)Mx", 6200)
            s.fpe2("F\(i)Tg", 2000)
        }
        s.ui16("FS! ", mask)
        return s
    }
}

final class FanReaderTests: XCTestCase {
    func testAppleSiliconFans() {
        let fans = FanReader.fans(FakeSMC.appleSilicon(fans: 2, manual: [1]).read)
        XCTAssertEqual(fans.count, 2)
        XCTAssertEqual(fans[0].currentRPM, 1350)
        XCTAssertEqual(fans[0].mode, .automatic)
        XCTAssertEqual(fans[1].mode, .manual)
        XCTAssertEqual(fans[0].adjustableRange, 1200...5700)
        XCTAssertEqual(fans[0].fraction!, (1350 - 1200) / (5779 - 1200), accuracy: 0.0001)
        XCTAssertEqual(fans[0].name, "风扇 1")
    }

    func testIntelMaskMode() {
        let fans = FanReader.fans(FakeSMC.intelLegacy(fans: 2, mask: 0b10).read)
        XCTAssertEqual(fans.map(\.mode), [.automatic, .manual])
        XCTAssertEqual(fans[0].minimumRPM, 2000)
    }

    func testLowercaseModeKey() {
        let smc = FakeSMC.appleSiliconLowercase(fans: 2, manual: [0])
        XCTAssertEqual(FanReader.modeKey(0, smc.read), "F0md")
        XCTAssertEqual(FanReader.fans(smc.read).map(\.mode), [.manual, .automatic])
    }

    func testSystemIdleModeIsAutomatic() {
        var smc = FakeSMC.appleSilicon(fans: 2)
        smc.ui8("F0Md", 3)
        smc.float("F0Ac", 0)
        smc.ui8("F1Md", 2)
        XCTAssertEqual(FanReader.fans(smc.read).map(\.mode), [.automatic, .manual])
    }

    func testNoFans() {
        XCTAssertTrue(FanReader.fans(FakeSMC().read).isEmpty)
        var s = FakeSMC()
        s.ui8("FNum", 0)
        XCTAssertTrue(FanReader.fans(s.read).isEmpty)
    }
}

final class FanPlanTests: XCTestCase {
    func testFixedOnAppleSiliconUnlocksAndClamps() throws {
        let smc = FakeSMC.appleSilicon(fans: 2)
        let plan = try FanWritePlan.make(.fixed(fan: 1, rpm: 9000), read: smc.read).get()
        XCTAssertTrue(plan.unlock)
        XCTAssertEqual(plan.modeWrites, [SMCWrite("F1Md", [1])])
        XCTAssertEqual(plan.appliedRPM, [1: 5779])
        XCTAssertEqual(plan.targetWrites.first?.key, "F1Tg")
        XCTAssertEqual(SMCValue.decode(type: "flt ", bytes: plan.targetWrites[0].bytes), 5779)

        let low = try FanWritePlan.make(.fixed(fan: 0, rpm: 100), read: smc.read).get()
        XCTAssertEqual(low.appliedRPM, [0: 1200], "不低于最低转速")
    }

    func testFixedWithLowercaseKeyAndNoUnlock() throws {
        let smc = FakeSMC.appleSiliconLowercase(fans: 1)
        let plan = try FanWritePlan.make(.fixed(fan: 0, rpm: 3000), read: smc.read).get()
        XCTAssertFalse(plan.unlock, "没有 Ftst 时直接写模式键")
        XCTAssertEqual(plan.modeWrites, [SMCWrite("F0md", [1])])
        XCTAssertEqual(plan.appliedRPM, [0: 3000])
        let auto = try FanWritePlan.make(.automatic(fan: nil), read: FakeSMC.appleSiliconLowercase(fans: 1, manual: [0]).read).get()
        XCTAssertEqual(auto.modeWrites, [SMCWrite("F0md", [0])])
        XCTAssertFalse(auto.relock)
    }

    func testMaximum() throws {
        let plan = try FanWritePlan.make(.maximum(fan: 0), read: FakeSMC.appleSilicon(fans: 1).read).get()
        XCTAssertEqual(plan.appliedRPM, [0: 5779])
    }

    func testFixedOnIntelSetsMaskBit() throws {
        let smc = FakeSMC.intelLegacy(fans: 2, mask: 0b01)
        let plan = try FanWritePlan.make(.fixed(fan: 1, rpm: 3000), read: smc.read).get()
        XCTAssertFalse(plan.unlock)
        XCTAssertEqual(plan.modeWrites, [SMCWrite("FS! ", [0, 0b11])])
        XCTAssertEqual(SMCValue.decode(type: "fpe2", bytes: plan.targetWrites[0].bytes), 3000)
    }

    func testAutomaticAll() throws {
        let smc = FakeSMC.appleSilicon(fans: 2, manual: [0, 1])
        let plan = try FanWritePlan.make(.automatic(fan: nil), read: smc.read).get()
        XCTAssertEqual(plan.modeWrites, [SMCWrite("F0Md", [0]), SMCWrite("F1Md", [0])])
        XCTAssertTrue(plan.relock)
        XCTAssertTrue(plan.targetWrites.isEmpty)
    }

    func testAutomaticOneKeepsLockWhileOtherManual() throws {
        let smc = FakeSMC.appleSilicon(fans: 2, manual: [0, 1])
        let plan = try FanWritePlan.make(.automatic(fan: 0), read: smc.read).get()
        XCTAssertEqual(plan.modeWrites, [SMCWrite("F0Md", [0])])
        XCTAssertFalse(plan.relock, "风扇 2 仍是手动，不能重新上锁")
    }

    func testAutomaticIntelClearsMask() throws {
        let plan = try FanWritePlan.make(.automatic(fan: nil), read: FakeSMC.intelLegacy(fans: 2, mask: 0b11).read).get()
        XCTAssertEqual(plan.modeWrites, [SMCWrite("FS! ", [0, 0])])
        XCTAssertFalse(plan.relock)
    }

    func testRestoreBothFansWhenModeWritesFailUntilFtstClears() throws {
        var smc = FakeSMC.appleSilicon(fans: 2, manual: [0, 1])
        smc.ui8("Ftst", 1)
        let plan = try FanWritePlan.make(.automatic(fan: nil), read: smc.read).get()
        var writes: [SMCWrite] = []
        let failed = plan.restoreAutomatic(read: { smc.read($0) }, write: { change in
            writes.append(change)
            if change.key == "Ftst" {
                smc.ui8(change.key, 0)
                smc.ui8("F0Md", 3)
                return 0
            }
            guard smc.read("Ftst")?.bytes == [0] else { return -1 }
            smc.ui8(change.key, 0)
            return 0
        }, wait: { _ in })

        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(writes.map(\.key), ["F0Md", "F1Md", "Ftst", "F1Md"])
        XCTAssertEqual(FanReader.fans(smc.read).map(\.mode), [.automatic, .automatic])
    }

    func testRestoreReportsModeThatNeverChangesAfterAcceptedWrite() throws {
        let smc = FakeSMC.appleSiliconLowercase(fans: 1, manual: [0])
        let plan = try FanWritePlan.make(.automatic(fan: nil), read: smc.read).get()
        let failed = plan.restoreAutomatic(read: smc.read, write: { _ in 0 }, wait: { _ in })
        XCTAssertEqual(failed, ["F0md"])
    }

    func testErrors() {
        let smc = FakeSMC.appleSilicon(fans: 1)
        XCTAssertEqual(FanWritePlan.make(.fixed(fan: 3, rpm: 2000), read: smc.read), .failure(.noSuchFan(3)))
        var noRange = FakeSMC.appleSilicon(fans: 1)
        noRange.keys["F0Mx"] = nil
        XCTAssertEqual(FanWritePlan.make(.maximum(fan: 0), read: noRange.read), .failure(.noRange(0)))
        var noMode = FakeSMC.appleSilicon(fans: 1)
        noMode.keys["F0Md"] = nil
        XCTAssertEqual(FanWritePlan.make(.fixed(fan: 0, rpm: 2000), read: noMode.read), .failure(.noControlKey))
        var oddType = FakeSMC.appleSilicon(fans: 1)
        oddType.keys["F0Tg"] = ("sp78", [0, 0])
        XCTAssertEqual(FanWritePlan.make(.fixed(fan: 0, rpm: 2000), read: oddType.read), .failure(.unsupportedTargetType("sp78")))
    }
}

final class FanCommandTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(FanCommand.parse(["status"]), .status)
        XCTAssertEqual(FanCommand.parse(["auto"]), .automatic(fan: nil))
        XCTAssertEqual(FanCommand.parse(["auto", "1"]), .automatic(fan: 1))
        XCTAssertEqual(FanCommand.parse(["set", "0", "2400"]), .fixed(fan: 0, rpm: 2400))
        XCTAssertEqual(FanCommand.parse(["max", "1"]), .maximum(fan: 1))
        for bad in [[], ["set", "0"], ["set", "9", "2000"], ["set", "0", "-5"], ["set", "0", "2000", "x"], ["auto", "x"], ["rm", "-rf"], ["status", "1"]] {
            XCTAssertNil(FanCommand.parse(bad), "\(bad)")
        }
        for c in [FanCommand.status, .automatic(fan: nil), .automatic(fan: 2), .fixed(fan: 1, rpm: 3000), .maximum(fan: 0)] {
            XCTAssertEqual(FanCommand.parse(c.arguments), c)
        }
        XCTAssertFalse(FanCommand.status.needsRoot)
        XCTAssertTrue(FanCommand.maximum(fan: 0).needsRoot)
    }

    func testHelperArguments() {
        let a = FanHelperArguments.parse(["set", "0", "2400", "--output", "/tmp/x.json", "--owner", "501"])
        XCTAssertEqual(a, FanHelperArguments(command: .fixed(fan: 0, rpm: 2400), output: "/tmp/x.json", owner: 501))
        XCTAssertEqual(FanHelperArguments.parse(["status"])?.output, nil)
        XCTAssertNil(FanHelperArguments.parse(["auto", "--output", "relative.json"]))
        XCTAssertNil(FanHelperArguments.parse(["auto", "--owner", "me"]))
        XCTAssertNil(FanHelperArguments.parse(["auto", "--output"]))
    }

    func testPrivilegedCommand() {
        let c = PrivilegedCommand.fan(helperPath: "/Applications/My Apps/Runvitra.app/Contents/MacOS/runvitra-fan",
                                      command: .fixed(fan: 0, rpm: 2400), output: "/tmp/fan.json", ownerUID: 501)
        XCTAssertEqual(c.kind, .fan)
        XCTAssertEqual(c.steps.count, 1)
        XCTAssertEqual(c.shellScript, "'/Applications/My Apps/Runvitra.app/Contents/MacOS/runvitra-fan' 'set' '0' '2400' '--output' '/tmp/fan.json' '--owner' '501'")
        XCTAssertTrue(c.appleScript.hasSuffix("with administrator privileges"))
        XCTAssertEqual(FanHelperArguments.parse(Array(c.steps[0].dropFirst()))?.command, .fixed(fan: 0, rpm: 2400))
    }
}

final class AppCoverageTests: XCTestCase {
    func testObservedAppsCoverageIsSeparate() {
        var db = HistoryDatabase(createdAt: Date(timeIntervalSince1970: 0))
        let t0 = Date(timeIntervalSince1970: 100_000)
        for s in 0...60 {
            db.observeApps([], at: t0.addingTimeInterval(Double(s) * 5), interval: 5)
        }
        XCTAssertEqual(db.appsCoveredSeconds(last: 3600, now: t0.addingTimeInterval(300)), 300, accuracy: 0.001)
        XCTAssertEqual(db.coveredSeconds(last: 3600, now: t0.addingTimeInterval(300)), 0, "资源记录的覆盖时间不受影响")
        // 间隔太久视为中断。
        db.observeApps([], at: t0.addingTimeInterval(1000), interval: 5)
        XCTAssertEqual(db.appCoverage?.count, 2)
    }
}
