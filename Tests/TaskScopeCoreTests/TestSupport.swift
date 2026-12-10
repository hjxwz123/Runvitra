import Foundation
@testable import TaskScopeCore

enum Fixtures {
    static func raw(
        pid: Int32,
        start: UInt64 = 1_000_000,
        ppid: Int32 = 1,
        uid: UInt32 = 501,
        name: String? = nil,
        path: String? = nil,
        cpu: Measured<UInt64> = .value(0),
        memory: Measured<UInt64> = .value(1024),
        read: Measured<UInt64> = .value(0),
        write: Measured<UInt64> = .value(0),
        threads: Measured<Int> = .value(1)
    ) -> RawProcessSample {
        RawProcessSample(
            identity: ProcessIdentity(pid: pid, startMicroseconds: start),
            parentPID: ppid,
            uid: uid,
            name: name ?? "proc\(pid)",
            executablePath: path,
            cpuTimeNanos: cpu,
            memoryFootprint: memory,
            residentMemory: memory,
            diskReadBytes: read,
            diskWrittenBytes: write,
            threadCount: threads
        )
    }

    static func record(
        pid: Int32,
        start: UInt64 = 1_000_000,
        ppid: Int32 = 1,
        uid: UInt32 = 501,
        user: String = "alice",
        name: String? = nil,
        path: String? = nil,
        cpu: Measured<Double> = .value(0),
        memory: Measured<UInt64> = .value(1024),
        readRate: Measured<Double> = .value(0),
        writeRate: Measured<Double> = .value(0),
        cpuDelta: UInt64? = nil,
        readDelta: UInt64? = nil,
        writeDelta: UInt64? = nil
    ) -> ProcessRecord {
        ProcessRecord(
            identity: ProcessIdentity(pid: pid, startMicroseconds: start),
            parentPID: ppid,
            uid: uid,
            userName: user,
            name: name ?? "proc\(pid)",
            executablePath: path,
            architecture: .appleSilicon,
            runState: .running,
            nice: 0,
            cpuCorePercent: cpu,
            cpuTimeTotal: .value(1),
            memoryFootprint: memory,
            residentMemory: memory,
            diskReadRate: readRate,
            diskWriteRate: writeRate,
            diskReadTotal: .value(0),
            diskWriteTotal: .value(0),
            threadCount: .value(1),
            cpuDeltaNanos: cpuDelta,
            diskReadDelta: readDelta,
            diskWriteDelta: writeDelta
        )
    }

    static func app(pid: Int32, name: String, bundle: String?, id: String? = nil, regular: Bool = true) -> AppDescriptor {
        AppDescriptor(
            pid: pid,
            bundleIdentifier: id,
            name: name,
            bundlePath: bundle,
            executablePath: bundle.map { $0 + "/Contents/MacOS/" + name },
            isRegular: regular
        )
    }
}
