import Darwin
import Foundation
import RunvitraCore

/// 用 sysctl(KERN_PROC_ALL) 列出进程，用 libproc 读取每个进程的资源用量。
///
/// - 进程列表、父进程、用户、启动时间对所有进程都可读。
/// - CPU 时间、内存、磁盘 I/O（proc_pid_rusage）和线程数（PROC_PIDTASKINFO）只对
///   当前用户自己的进程可读；其他用户（root、_windowserver 等）的进程返回 EPERM，
///   Runvitra 显示为「无权限」，不显示为 0。
/// - 不使用 task_for_pid，不需要任何特殊权限。
public final class ProcessSampler {
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    /// 可执行文件路径缓存（进程生命周期内不变）。读不到的记为空字符串，避免反复失败的系统调用。
    private var pathCache: [ProcessIdentity: String] = [:]

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebaseNumer = UInt64(max(1, info.numer))
        timebaseDenom = UInt64(max(1, info.denom))
    }

    // MARK: 采样

    public func sample(includeTaskInfo: Bool = true) -> [RawProcessSample] {
        let list = Self.allProcesses()
        var result: [RawProcessSample] = []
        result.reserveCapacity(list.count)
        var nextCache: [ProcessIdentity: String] = [:]
        nextCache.reserveCapacity(list.count)

        for kp in list {
            let identity = Self.identity(from: kp)
            let pid = identity.pid

            let path: String?
            if let cached = pathCache[identity] {
                path = cached.isEmpty ? nil : cached
                nextCache[identity] = cached
            } else {
                let p = Self.executablePath(pid: pid)
                nextCache[identity] = p ?? ""
                path = p
            }

            let name: String
            if let path, !path.isEmpty {
                name = (path as NSString).lastPathComponent
            } else {
                name = Self.processName(pid: pid) ?? CStringTuple.string(kp.kp_proc.p_comm)
            }

            var extras = RawProcessExtras(processGroupID: kp.kp_eproc.e_pgid)
            let usage = readUsage(pid: pid, extras: &extras)
            let threads = includeTaskInfo ? Self.readTaskInfo(pid: pid, extras: &extras) : .pending

            result.append(RawProcessSample(
                identity: identity,
                parentPID: kp.kp_eproc.e_ppid,
                uid: kp.kp_eproc.e_ucred.cr_uid,
                name: name,
                executablePath: path,
                architecture: Self.architecture(flags: kp.kp_proc.p_flag),
                runState: Self.runState(kp.kp_proc.p_stat),
                nice: Int32(kp.kp_proc.p_nice),
                cpuTimeNanos: usage.cpu,
                memoryFootprint: usage.footprint,
                residentMemory: usage.resident,
                diskReadBytes: usage.read,
                diskWrittenBytes: usage.written,
                threadCount: threads,
                extras: extras
            ))
        }
        pathCache = nextCache
        // 能耗计数只有 Apple 芯片的内核会填写；所有可读进程都是 0 时（Intel、虚拟机）视为不支持，
        // 不能显示成 0。
        // 这种情况下其他用户的进程即使有权限也读不到，因此一律显示「不支持」而不是「无权限」。
        let anyEnergy = result.contains { ($0.extras.energyNanojoules.value ?? 0) > 0 }
        if !anyEnergy {
            for i in result.indices where result[i].extras.energyNanojoules.status != .pending {
                result[i].extras.energyNanojoules = .unsupported
            }
        }
        return result
    }

    struct Usage {
        var cpu: Measured<UInt64>
        var footprint: Measured<UInt64>
        var resident: Measured<UInt64>
        var read: Measured<UInt64>
        var written: Measured<UInt64>
    }

    /// rusage_info_v6 带能耗字段；内核不支持时退回 v4。
    private var useV6 = true

    func readUsage(pid: Int32, extras: inout RawProcessExtras) -> Usage {
        var info = rusage_info_v6()
        var rc: Int32 = -1
        if useV6 {
            rc = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, rebound)
                }
            }
            if rc != 0 && errno == EINVAL { useV6 = false }
        }
        var energyAvailable = useV6
        if !useV6 {
            energyAvailable = false
            var v4 = rusage_info_v4()
            rc = withUnsafeMutablePointer(to: &v4) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            // v4 是 v6 的前缀，字段位置相同。
            withUnsafeBytes(of: v4) { src in
                withUnsafeMutableBytes(of: &info) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, dst.count)]))
                }
            }
        }
        guard rc == 0 else {
            let status = Self.status(forErrno: errno)
            extras.markCounters(status)
            if !energyAvailable { extras.energyNanojoules = .unsupported }
            return Usage(cpu: .withoutValue(status), footprint: .withoutValue(status), resident: .withoutValue(status), read: .withoutValue(status), written: .withoutValue(status))
        }
        extras.idleWakeups = .value(info.ri_pkg_idle_wkups)
        extras.interruptWakeups = .value(info.ri_interrupt_wkups)
        extras.peakFootprint = .value(info.ri_lifetime_max_phys_footprint)
        #if arch(arm64)
        extras.energyNanojoules = energyAvailable ? .value(info.ri_energy_nj) : .unsupported
        #else
        extras.energyNanojoules = .unsupported
        #endif
        // ri_user_time / ri_system_time 的单位是 Mach 绝对时间，在 Apple 芯片上需要按 timebase 换算成纳秒。
        let ticks = info.ri_user_time &+ info.ri_system_time
        return Usage(
            cpu: .value(machToNanos(ticks)),
            footprint: .value(info.ri_phys_footprint),
            resident: .value(info.ri_resident_size),
            read: .value(info.ri_diskio_bytesread),
            written: .value(info.ri_diskio_byteswritten)
        )
    }

    func machToNanos(_ ticks: UInt64) -> UInt64 {
        if timebaseNumer == timebaseDenom { return ticks }
        // 先除后乘再补余数，避免溢出且保持精确。
        return ticks / timebaseDenom * timebaseNumer + (ticks % timebaseDenom) * timebaseNumer / timebaseDenom
    }

    // MARK: 进程列表与身份

    public static func allProcesses() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        let mibCount = u_int(mib.count)
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0..<4 {
            var size = 0
            guard sysctl(&mib, mibCount, nil, &size, nil, 0) == 0, size > 0 else { return [] }
            let capacity = size / stride + 64
            var buffer = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
            var bytes = capacity * stride
            let rc = buffer.withUnsafeMutableBytes { raw -> Int32 in
                sysctl(&mib, mibCount, raw.baseAddress, &bytes, nil, 0)
            }
            if rc == 0 {
                return Array(buffer.prefix(bytes / stride))
            }
            if errno != ENOMEM { return [] }
        }
        return []
    }

    static func identity(from kp: kinfo_proc) -> ProcessIdentity {
        let tv = kp.kp_proc.p_un.__p_starttime
        let micros = UInt64(max(0, tv.tv_sec)) &* 1_000_000 &+ UInt64(max(0, Int64(tv.tv_usec)))
        return ProcessIdentity(pid: kp.kp_proc.p_pid, startMicroseconds: micros)
    }

    /// 重新查询某个 PID 当前的身份，用于结束进程、调整优先级之前的核对。
    public static func lookupIdentity(pid: Int32) -> IdentityLookup {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let mibCount = u_int(mib.count)
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        let rc = sysctl(&mib, mibCount, &info, &size, nil, 0)
        if rc != 0 {
            return .failed(String(cString: strerror(errno)))
        }
        guard size > 0, info.kp_proc.p_pid == pid else { return .notFound }
        if info.kp_proc.p_stat == 5 /* SZOMB */ { return .notFound }
        return .found(identity(from: info))
    }

    public static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    static func processName(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let len = proc_name(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    /// PROC_PIDTASKINFO：线程数、虚拟内存、上下文切换、缺页、Mach 消息与系统调用次数。
    static func readTaskInfo(pid: Int32, extras: inout RawProcessExtras) -> Measured<Int> {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let rc = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard rc == size else {
            let s = status(forErrno: errno)
            extras.markTaskInfo(s)
            return .withoutValue(s)
        }
        func counter(_ v: Int32) -> Measured<UInt64> { .value(UInt64(UInt32(bitPattern: v))) }
        extras.virtualSize = .value(info.pti_virtual_size)
        extras.runningThreads = .value(Int(info.pti_numrunning))
        extras.contextSwitches = counter(info.pti_csw)
        extras.faults = counter(info.pti_faults)
        extras.pageins = counter(info.pti_pageins)
        extras.machMessagesSent = counter(info.pti_messages_sent)
        extras.machMessagesReceived = counter(info.pti_messages_received)
        extras.machSyscalls = counter(info.pti_syscalls_mach)
        extras.unixSyscalls = counter(info.pti_syscalls_unix)
        return .value(Int(info.pti_threadnum))
    }

    static func threadCount(pid: Int32) -> Measured<Int> {
        var extras = RawProcessExtras()
        return readTaskInfo(pid: pid, extras: &extras)
    }

    static func status(forErrno code: Int32) -> MeasurementStatus {
        switch code {
        case EPERM, EACCES: return .denied
        case ENOTSUP: return .unsupported
        default: return .unavailable
        }
    }

    static func architecture(flags: Int32) -> ProcessArchitecture {
        #if arch(arm64)
        let translated: Int32 = 0x0002_0000 // P_TRANSLATED：在 Rosetta 下运行
        return (flags & translated) != 0 ? .intelTranslated : .appleSilicon
        #else
        return .intel
        #endif
    }

    static func runState(_ stat: CChar) -> ProcessRunState {
        switch stat {
        case 1: return .idle      // SIDL
        case 2: return .running   // SRUN
        case 3: return .sleeping  // SSLEEP
        case 4: return .stopped   // SSTOP
        case 5: return .zombie    // SZOMB
        default: return .unknown
        }
    }
}

/// uid ↔ 用户名、全名。结果缓存；线程安全。
public final class UserDirectory: @unchecked Sendable {
    public static let shared = UserDirectory()

    private let lock = NSLock()
    private var names: [UInt32: String] = [:]
    private var fullNames: [UInt32: String?] = [:]
    private var uids: [String: UInt32?] = [:]

    public init() {}

    public func name(for uid: UInt32) -> String {
        lock.lock(); defer { lock.unlock() }
        if let n = names[uid] { return n }
        var result = String(uid)
        if let pw = getpwuid(uid), let cname = pw.pointee.pw_name {
            result = String(cString: cname)
        }
        names[uid] = result
        return result
    }

    public func fullName(for uid: UInt32) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = fullNames[uid] { return cached }
        var result: String?
        if let pw = getpwuid(uid), let gecos = pw.pointee.pw_gecos {
            let s = String(cString: gecos)
            result = s.isEmpty ? nil : s
        }
        fullNames[uid] = result
        return result
    }

    public func uid(for name: String) -> UInt32? {
        lock.lock(); defer { lock.unlock() }
        if let cached = uids[name] { return cached }
        var result: UInt32?
        if let pw = getpwnam(name) { result = pw.pointee.pw_uid }
        uids[name] = result
        return result
    }
}
