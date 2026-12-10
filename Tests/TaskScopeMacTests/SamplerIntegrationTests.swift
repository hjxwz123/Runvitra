import Darwin
import XCTest
@testable import TaskScopeCore
@testable import TaskScopeMac

/// 在真实 macOS 上运行的集成测试（CI 的 macOS runner）。验证系统接口确实返回了合理的数据。
final class ProcessSamplerTests: XCTestCase {
    func testSamplesOwnProcessWithMeasuredValues() throws {
        let sampler = ProcessSampler()
        let samples = sampler.sample()
        XCTAssertGreaterThan(samples.count, 10, "a running Mac has many processes")
        let me = try XCTUnwrap(samples.first { $0.identity.pid == getpid() })
        XCTAssertEqual(me.uid, getuid())
        XCTAssertNotNil(me.executablePath)
        XCTAssertTrue(me.cpuTimeNanos.isMeasured)
        XCTAssertGreaterThan(me.memoryFootprint.value ?? 0, 1_000_000)
        XCTAssertGreaterThan(me.threadCount.value ?? 0, 0)
        XCTAssertTrue(me.diskReadBytes.isMeasured)
    }

    func testOtherUsersProcessesAreDeniedNotZero() throws {
        guard getuid() != 0 else { throw XCTSkip("running as root") }
        let samples = ProcessSampler().sample()
        let foreign = samples.filter { $0.uid != getuid() && $0.identity.pid > 1 }
        XCTAssertFalse(foreign.isEmpty)
        // 其他用户的进程：要么被拒绝，要么（极少数）可读；绝不能是伪造的 0。
        for s in foreign {
            XCTAssertTrue(s.cpuTimeNanos.status == .denied || s.cpuTimeNanos.isMeasured || s.cpuTimeNanos.status == .unavailable, "\(s.name): \(s.cpuTimeNanos.status)")
        }
        XCTAssertTrue(foreign.contains { $0.cpuTimeNanos.status == .denied })
    }

    func testCPUPercentBecomesMeasuredOnSecondSample() throws {
        let sampler = ProcessSampler()
        var engine = ProcessMetricsEngine()
        let t0 = ProcessInfo.processInfo.systemUptime
        _ = engine.ingest(sampler.sample(), timestamp: t0) { UserDirectory.shared.name(for: $0) }
        // 制造一点 CPU 负载。
        var x = 0.0
        for i in 0..<3_000_000 { x += sqrt(Double(i)) }
        XCTAssertGreaterThan(x, 0)
        let records = engine.ingest(sampler.sample(), timestamp: ProcessInfo.processInfo.systemUptime) { UserDirectory.shared.name(for: $0) }
        let me = try XCTUnwrap(records.first { $0.pid == getpid() })
        let cpu = try XCTUnwrap(me.cpuCorePercent.value)
        XCTAssertGreaterThan(cpu, 0)
        XCTAssertEqual(me.userName, UserDirectory.shared.name(for: getuid()))
    }

    func testLookupIdentity() throws {
        let me = try XCTUnwrap(ProcessSampler().sample().first { $0.identity.pid == getpid() })
        XCTAssertEqual(ProcessSampler.lookupIdentity(pid: getpid()), .found(me.identity))
        XCTAssertEqual(ProcessSampler.lookupIdentity(pid: 99_999_999), .notFound)
    }
}

final class SystemSamplerTests: XCTestCase {
    func testCPUAndMemory() throws {
        let s = SystemSampler()
        let ticks = s.cpuTicks()
        XCTAssertEqual(ticks.count, SystemSampler.cpuInfo().logicalCores)
        let memory = try XCTUnwrap(s.memory().value)
        XCTAssertGreaterThan(memory.totalBytes, 1 << 30)
        XCTAssertGreaterThan(memory.usedBytes, 0)
        XCTAssertLessThanOrEqual(memory.usedBytes, memory.totalBytes)
        XCTAssertNotNil(s.loadAverage())
        XCTAssertNotNil(Sysctl.bootDate())
    }

    func testCPUInfo() {
        let info = SystemSampler.cpuInfo()
        XCTAssertFalse(info.brand.isEmpty)
        XCTAssertGreaterThan(info.logicalCores, 0)
        #if arch(arm64)
        XCTAssertEqual(info.nominalFrequencyHz, .unsupported, "Apple silicon does not publish a nominal frequency")
        #endif
    }

    func testDiskNetworkGPUDoNotCrash() {
        let disks = DiskSampler().sample()
        XCTAssertFalse(disks.isEmpty, "at least one block storage device")
        XCTAssertFalse(DiskSampler.volumes().isEmpty)
        let interfaces = NetworkSampler().sample()
        XCTAssertTrue(interfaces.contains { $0.kind == .loopback }, "lo0 is always present")
        _ = GPUSampler().sample()
    }

    func testSamplingServiceDeliversResults() {
        let expectation = expectation(description: "two samples")
        expectation.expectedFulfillmentCount = 2
        var results: [SamplingResult] = []
        let service = SamplingService { result in
            results.append(result)
            if results.count <= 2 { expectation.fulfill() }
        }
        service.start(interval: 0.5)
        wait(for: [expectation], timeout: 10)
        service.stop()
        XCTAssertEqual(results.first?.interval, 0)
        XCTAssertTrue(results.first?.system.cpu.status == .pending)
        XCTAssertGreaterThan(results.last?.interval ?? 0, 0)
        XCTAssertNotNil(results.last?.system.cpu.value)
    }
}

final class ControlTests: XCTestCase {
    @MainActor
    func testTerminationVerifiesIdentity() throws {
        let pid = try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], workingDirectory: nil)
        guard case .found(let identity) = ProcessSampler.lookupIdentity(pid: pid) else {
            return XCTFail("spawned process not found")
        }
        // 启动时间不一致：拒绝执行，进程仍然存在。
        let wrong = ProcessIdentity(pid: pid, startMicroseconds: identity.startMicroseconds + 1)
        let refused = ProcessControl.terminate(wrong, name: "sleep", kind: .forceKill)
        XCTAssertFalse(refused.isSuccess)
        XCTAssertEqual(kill(pid, 0), 0, "process must still be alive")

        // 身份一致：执行。
        let done = ProcessControl.terminate(identity, name: "sleep", kind: .quit)
        XCTAssertTrue(done.isSuccess, done.message)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, ProcessSampler.lookupIdentity(pid: pid) != .notFound {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(ProcessSampler.lookupIdentity(pid: pid), .notFound)

        // 已退出：拒绝执行。
        let again = ProcessControl.terminate(identity, name: "sleep", kind: .forceKill)
        XCTAssertFalse(again.isSuccess)
    }

    @MainActor
    func testRefusesProtectedTargets() {
        let outcome = ProcessControl.terminate(ProcessIdentity(pid: 1, startMicroseconds: 0), name: "launchd", kind: .forceKill)
        XCTAssertFalse(outcome.isSuccess)
    }

    func testRunExecutableRejectsNonExecutable() {
        XCTAssertThrowsError(try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/etc/hosts"), arguments: [], workingDirectory: nil))
        XCTAssertThrowsError(try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/tmp"), arguments: [], workingDirectory: nil))
    }

    func testArgumentsAreNotInterpretedByShell() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("taskscope-shell-\(UUID().uuidString)")
        // 如果经过 shell，`;` 后面的 touch 会执行并创建文件。
        let pid = try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/bin/echo"), arguments: ["hello; touch \(marker.path)"], workingDirectory: nil)
        XCTAssertGreaterThan(pid, 0)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testPriorityCanOnlyBeLowered() throws {
        let pid = try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], workingDirectory: nil)
        defer { kill(pid, SIGKILL) }
        guard case .found(let identity) = ProcessSampler.lookupIdentity(pid: pid) else { return XCTFail() }
        let lowered = ProcessControl.setPriority(identity, name: "sleep", currentNice: 0, processUID: getuid(), level: .belowNormal)
        XCTAssertTrue(lowered.isSuccess, lowered.message)
        XCTAssertEqual(ProcessControl.currentNice(pid: pid), 10)
        if getuid() != 0 {
            let raised = ProcessControl.setPriority(identity, name: "sleep", currentNice: 10, processUID: getuid(), level: .normal)
            XCTAssertFalse(raised.isSuccess)
        }
    }
}

final class SystemInfoTests: XCTestCase {
    func testLaunchctlSystemDomainParses() throws {
        do {
            let services = try LaunchdReader.services(domain: .system, plists: [])
            XCTAssertGreaterThan(services.count, 20)
            XCTAssertTrue(services.contains { $0.status.isRunning })
        } catch {
            throw XCTSkip("launchctl print system unavailable here: \(error)")
        }
    }

    func testLaunchctlUserDomain() throws {
        do {
            let services = try LaunchdReader.services(domain: .user, plists: [])
            XCTAssertFalse(services.isEmpty)
        } catch {
            throw XCTSkip("no GUI domain on this runner: \(error)")
        }
    }

    func testPlistsParse() {
        let items = LaunchdReader.plists(includeSystem: true)
        XCTAssertGreaterThan(items.count, 50, "macOS ships hundreds of launchd plists")
        XCTAssertTrue(items.contains { $0.scope == .systemDaemon })
    }

    func testStartupItemsDoNotCrash() {
        _ = StartupItemsReader.launchdItems()
    }

    func testCodeSignatureOfSystemBinary() {
        let info = CodeSignature.info(forPath: "/bin/ls")
        XCTAssertEqual(info.validity, .valid)
        XCTAssertTrue(info.isApple)
        XCTAssertEqual(info.publisher, "Apple")
    }

    func testSessionsAndUsers() {
        _ = UserSessions.sessions()
        _ = UserSessions.consoleUID()
        XCTAssertEqual(UserDirectory.shared.name(for: 0), "root")
        XCTAssertEqual(UserDirectory.shared.uid(for: "root"), 0)
    }

    func testRunningAppsDescriptors() {
        let apps = RunningApps.descriptors()
        for app in apps { XCTAssertGreaterThan(app.pid, 0) }
    }
}
