import XCTest
@testable import RunvitraCore

final class FanControlTests: XCTestCase {
    func testPresetIsBoundToFanCountAndIndependentRanges() throws {
        var smc = FakeSMC.appleSilicon(fans: 2)
        smc.float("F1Mx", 6200)
        let fans = FanReader.fans(smc.read)
        let p = FanPreset(name: "Desk", settings: [.percent(50), .percent(50)])
        XCTAssertEqual(p.command(for: fans), .preset([3490, 3700]))
        XCTAssertEqual(try JSONDecoder().decode(FanPreset.self, from: JSONEncoder().encode(p)), p)
        XCTAssertNil(p.command(for: fans.reversed()))
        XCTAssertNil(p.command(for: [fans[0]]))
        XCTAssertEqual(FanCommand.parse(["preset", "auto", "2300"]), .preset([nil, 2300]))
        for args in [[], ["-1"], ["20001"], ["nan"], Array(repeating: "1", count: 9)] {
            XCTAssertNil(FanCommand.parse(["preset"] + args))
        }
    }

    func testGroupWritesUseFreshIntelMaskAndRollBackOnFailure() throws {
        var smc = FakeSMC.intelLegacy(fans: 2)
        var fail = false
        var writes = 0
        let actuator = FanActuator(read: { smc.read($0) }, write: { change in
            writes += 1
            if fail && change.key == "F1Tg" { return -1 }
            smc.keys[change.key]?.1 = change.bytes
            return 0
        }, wait: { _ in })
        XCTAssertThrowsError(try actuator.apply(.preset([3000])))
        XCTAssertEqual(writes, 0)
        try actuator.apply(.preset([3000, 3200]))
        XCTAssertEqual(smc.keys["FS! "]?.1, [0, 3])
        try actuator.apply(.preset([nil, 3300]))
        XCTAssertEqual(smc.keys["FS! "]?.1, [0, 2])
        fail = true
        XCTAssertThrowsError(try actuator.apply(.preset([3400, 3500])))
        XCTAssertEqual(smc.keys["FS! "]?.1, [0, 0])
    }

    func testCurveEditingAndInterpolation() {
        var curve = FanCurve.balanced
        XCTAssertEqual(curve.percent(at: 20), 15)
        XCTAssertEqual(curve.percent(at: 70), 67.5)
        XCTAssertEqual(curve.percent(at: 92), 100)
        curve.move(1, degrees: 96, percent: 95)
        XCTAssertEqual(curve.points[1], .init(62, 55))
        curve.move(4, degrees: 100, percent: 0)
        XCTAssertEqual(curve.points.last, .init(85, 100))
        XCTAssertFalse(FanCurve([.init(40, 10), .init(41, 100)]).valid)
        XCTAssertFalse(FanCurve([.init(30, 90), .init(60, 10), .init(80, 100)]).valid)
        XCTAssertFalse(FanCurve([.init(Int.max, 10), .init(42, 100)]).valid)
        XCTAssertNil(curve.percent(at: .nan))
    }

    func testCurveRisesImmediatelyAndWaitsToFall() {
        let fans = FanReader.fans(FakeSMC.appleSiliconLowercase(fans: 2).read)
        let preset = FanPreset(name: "Work", settings: [.curve(.balanced), .percent(20)])
        XCTAssertNil(preset.command(for: fans))
        var policy = FanCurvePolicy(preset.settings)
        XCTAssertEqual(policy.targets(fans, temperature: 50, now: 0), .preset([2500, 2000]))
        XCTAssertEqual(policy.targets(fans, temperature: 65, now: 2), .preset([3750, 2000]))
        for t in [4.0, 6, 8, 10] {
            XCTAssertEqual(policy.targets(fans, temperature: 50, now: t), .preset([3750, 2000]))
        }
        XCTAssertEqual(policy.targets(fans, temperature: 50, now: 12), .preset([2500, 2000]))
        XCTAssertEqual(policy.targets(fans, temperature: 86, now: 14), .preset([6000, 6000]))
        XCTAssertNil(policy.targets(fans, temperature: 95, now: 15))
        XCTAssertNil(policy.targets(fans, temperature: .nan, now: 15))
        XCTAssertNil(policy.targets(fans, temperature: 50, now: 25))
    }

    func testMissingHotSensorOrOnlyBatteryCannotControlFans() throws {
        XCTAssertNil(FanCurveSensors(temperatureKeys: ["TB1T", "Tf06"]))
        let sensors = try XCTUnwrap(FanCurveSensors(temperatureKeys: ["Te05", "Tp0b", "Tf06"]))
        var smc = FakeSMC()
        smc.float("Te05", 60); smc.float("Tp0b", 70); smc.float("Tf06", 110)
        XCTAssertEqual(sensors.maximum(smc.read), 70)
        smc.keys.removeValue(forKey: "Tp0b")
        XCTAssertNil(sensors.maximum(smc.read))
    }

    func testLeaseExpiresEvenIfAHeartbeatWasBufferedDuringSleep() {
        var lease = FanCurveLease(now: 10)
        XCTAssertTrue(lease.valid(at: 12, pulse: true))
        XCTAssertTrue(lease.valid(at: 18))
        XCTAssertFalse(lease.valid(at: 19, pulse: true))
        XCTAssertFalse(lease.valid(at: 20))
    }

    func testHelperRejectsInvalidCurvesAndStaticQueueCannotRunSessions() throws {
        let valid = FanCommand.curve([.automatic, .curve(.balanced)])
        XCTAssertEqual(FanCommand.parse(valid.arguments), valid)
        XCTAssertTrue(valid.needsRoot)
        var q = FanControlQueue()
        q.submit(valid, now: 0)
        XCTAssertFalse(q.busy)
        for settings: [FanSetting] in [[], [.percent(20)], [.curve(.balanced), .percent(-5)],
                                      [.curve(FanCurve([]))], Array(repeating: .curve(.balanced), count: 9)] {
            XCTAssertNil(FanCommand.parse(FanCommand.curve(settings).arguments))
        }
        XCTAssertNil(FanCommand.parse(["curve", "?"]))
        XCTAssertNil(FanCommand.parse(["curve", String(repeating: "a", count: 8193)]))
    }

    func testMissingControlKeyDoesNotStrandOtherFanInManual() {
        var smc = FakeSMC.appleSilicon(fans: 2, manual: [0, 1])
        smc.keys.removeValue(forKey: "F0Md")
        let writer = FanActuator(read: { smc.read($0) }, write: { change in
            smc.keys[change.key]?.1 = change.bytes
            return 0
        }, wait: { _ in })
        XCTAssertThrowsError(try writer.apply(.automatic(fan: nil)))
        XCTAssertEqual(smc.keys["F1Md"]?.1, [0])
        XCTAssertEqual(FanReader.fans(smc.read).map(\.mode), [.unknown, .automatic])
    }

    func testLostSessionMidWriteReturnsBothFans() throws {
        var smc = FakeSMC.appleSilicon(fans: 2)
        let writer = FanActuator(read: { smc.read($0) }, write: { change in
            smc.keys[change.key]?.1 = change.bytes
            return 0
        }, wait: { _ in })
        var checks = 0
        XCTAssertThrowsError(try writer.apply(.preset([2200, 2800]), allowed: {
            checks += 1
            return checks < 4
        }))
        XCTAssertTrue(FanCommand.automatic(fan: nil).confirmed(by: FanReader.fans(smc.read)))
        XCTAssertEqual(smc.keys["Ftst"]?.1, [0])
    }

    func testLatestTargetPerFanAndGlobalReset() {
        var q = FanControlQueue()
        q.submit(.fixed(fan: 1, rpm: 2000), now: 0, delay: 0.3)
        q.submit(.fixed(fan: 1, rpm: 3000), now: 0.1, delay: 0.3)
        XCTAssertNil(q.begin(now: 0.31))
        q.submit(.maximum(fan: 0), now: 0.31)
        XCTAssertEqual(q.begin(now: 0.31), .maximum(fan: 0))
        XCTAssertNil(q.begin(now: 2))
        q.finish(success: true)
        XCTAssertEqual(q.begin(now: 2), .fixed(fan: 1, rpm: 3000))
        q.submit(.fixed(fan: 0, rpm: 4000), now: 3)
        q.submit(.automatic(fan: nil), now: 3.1)
        q.finish(success: false)
        XCTAssertEqual(q.begin(now: 4), .automatic(fan: nil))
        q.finish(success: true)
        XCTAssertFalse(q.busy)
    }

    func testReadbackChecksModeAndTargetNotInstantaneousRPM() {
        var fan = FanReading(index: 0, currentRPM: 2300, minimumRPM: 1200, maximumRPM: 5779, targetRPM: 5779, mode: .manual)
        XCTAssertTrue(FanCommand.maximum(fan: 0).confirmed(by: [fan]))
        XCTAssertFalse(FanCommand.fixed(fan: 0, rpm: 2300).confirmed(by: [fan]))
        fan.mode = .automatic
        XCTAssertFalse(FanCommand.maximum(fan: 0).confirmed(by: [fan]))
        XCTAssertFalse(FanCommand.automatic(fan: nil).confirmed(by: []))
    }
}
