import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import Security
import RunvitraCore

// 活动监视器所需的额外数据源。全部为公开接口或系统自带的命令行工具，不需要特权。

// MARK: - 逐进程网络（系统自带 nettop）

/// 逐进程网络流量。macOS 没有读取逐进程流量的公开 API；系统自带的 `/usr/bin/nettop`
/// 可以以普通用户身份列出每个进程当前连接的累计收发字节。Runvitra 定期运行一次
/// `nettop -P -L 1 -x -n` 并解析输出（不经过 shell）。工具不存在、输出格式不认识或
/// 连续失败时，逐进程网络显示为「不支持」。
public final class NettopMonitor: @unchecked Sendable {
    public struct Snapshot: Sendable {
        /// 自开始监测以来每个 PID 的接收 / 发送字节；status 不为 nil 时没有数据。
        public var bytesIn: [Int32: UInt64]
        public var bytesOut: [Int32: UInt64]
        /// 自开始监测以来每个 PID 的收 / 发包数；旧系统的 nettop 不能按列输出时为空。
        public var packetsIn: [Int32: UInt64]
        public var packetsOut: [Int32: UInt64]
        public var hasPackets: Bool
        public var status: MeasurementStatus?
        /// 最近一次 nettop 输出中出现的 PID（用来判断它能否看到其他用户的进程）。
        public var reportedPIDs: Set<Int32>
        /// 这份读数的时刻（单调时钟秒）。
        public var sampleTime: TimeInterval?
        var identities: [Int32: ProcessIdentity] = [:]
        var seesOtherUsers = false
    }

    public static let executable = "/usr/bin/nettop"

    private let queue = DispatchQueue(label: "Runvitra.nettop", qos: .utility)
    private let lock = NSLock()
    private var inAcc = MonotonicCounterAccumulator<Int32>()
    private var outAcc = MonotonicCounterAccumulator<Int32>()
    private var packetsInAcc = MonotonicCounterAccumulator<Int32>()
    private var packetsOutAcc = MonotonicCounterAccumulator<Int32>()
    private var hasPackets = false
    /// 先用 -J 只输出需要的列（含包数）；连续失败时退回默认列（没有包数也能用）。
    private var useColumnArguments = true
    private var succeeded = false
    private var failures = 0
    private var disabled = false
    private var running = false
    private var lastStart = -TimeInterval.infinity
    private var generation: UInt64 = 0
    private var lastPIDs = Set<Int32>()
    // 只在启动 nettop 时从已有进程快照提取一次身份，避免每轮复制约千项的原始记录。
    private var identities: [Int32: ProcessIdentity] = [:]
    private var sawOtherUsers = false
    private var lastReadEnd: Date?
    private var sampleTime: TimeInterval?

    /// 两次运行之间至少间隔的秒数（打开网络视图时较短）。
    public var minimumInterval: TimeInterval = 5

    public func configure(interval: TimeInterval) {
        lock.lock()
        if interval < minimumInterval { lastStart = -.infinity }
        minimumInterval = interval
        lock.unlock()
    }

    public init() {
        if !FileManager.default.isExecutableFile(atPath: Self.executable) { disabled = true }
    }

    /// 返回最近一次结果，并在需要时在后台触发下一次采集。
    public func snapshot(force: Bool = false, processes: [RawProcessSample] = []) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        if disabled {
            return Snapshot(bytesIn: [:], bytesOut: [:], packetsIn: [:], packetsOut: [:], hasPackets: false, status: .unsupported, reportedPIDs: [])
        }
        let now = ProcessInfo.processInfo.systemUptime
        // 与端口和 GPU 的轮询一样容许少量调度抖动，避免提前几毫秒的轮次把 6 秒推成 8 秒。
        if !running, force || now - lastStart >= minimumInterval - 0.05 {
            running = true
            lastStart = now
            let token = generation
            let scope = processes.map { ($0.identity, $0.uid) }
            queue.async { [weak self] in self?.runOnce(token: token, startedAt: now, scope: scope) }
        }
        return currentSnapshot()
    }

    private func currentSnapshot() -> Snapshot {
        if failures > 0 && (succeeded || !useColumnArguments) {
            return Snapshot(bytesIn: [:], bytesOut: [:], packetsIn: [:], packetsOut: [:], hasPackets: false,
                            status: .unavailable, reportedPIDs: [])
        }
        guard succeeded, sampleTime != nil else {
            return Snapshot(bytesIn: [:], bytesOut: [:], packetsIn: [:], packetsOut: [:], hasPackets: false, status: .pending, reportedPIDs: [])
        }
        return Snapshot(bytesIn: inAcc.values, bytesOut: outAcc.values,
                        packetsIn: packetsInAcc.values, packetsOut: packetsOutAcc.values, hasPackets: hasPackets,
                        status: nil, reportedPIDs: lastPIDs, sampleTime: sampleTime, identities: identities, seesOtherUsers: sawOtherUsers)
    }

    func resetBaseline() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        running = false
        lastStart = -.infinity
        sampleTime = nil
        inAcc.resetBaseline(); outAcc.resetBaseline()
        packetsInAcc.resetBaseline(); packetsOutAcc.resetBaseline()
    }

    /// 手动刷新和导出独享的计数器副本，不推进定时采样的累计量或时间戳。
    func oneShotCopy() -> NettopMonitor {
        let copy = NettopMonitor()
        lock.lock(); defer { lock.unlock() }
        copy.inAcc = inAcc; copy.outAcc = outAcc
        copy.packetsInAcc = packetsInAcc; copy.packetsOutAcc = packetsOutAcc
        copy.useColumnArguments = useColumnArguments
        copy.identities = identities
        copy.lastPIDs = lastPIDs
        copy.lastReadEnd = lastReadEnd
        copy.sampleTime = sampleTime
        copy.sawOtherUsers = sawOtherUsers
        copy.hasPackets = hasPackets
        return copy
    }

    /// 只在专用副本上调用。
    func readOnce() -> Snapshot {
        runOnce(token: generation, startedAt: ProcessInfo.processInfo.systemUptime)
        if !succeeded && useColumnArguments {
            useColumnArguments = false
            runOnce(token: generation, startedAt: ProcessInfo.processInfo.systemUptime)
        }
        return currentSnapshot()
    }

    private func runOnce(token: UInt64, startedAt: TimeInterval, scope: [(ProcessIdentity, UInt32)] = []) {
        lock.lock()
        guard token == generation else { lock.unlock(); return }
        let columns = useColumnArguments
        lock.unlock()
        // 独立导出/手动刷新没有常规快照；只查进程列表，不为每个 PID 另行调用系统工具。
        let processes = scope.isEmpty ? ProcessSampler.allProcesses().map {
            (ProcessSampler.identity(from: $0), $0.kp_eproc.e_ucred.cr_uid)
        } : scope
        let current = Dictionary(processes.map { ($0.0.pid, $0.0) }, uniquingKeysWith: { a, _ in a })
        let arguments = ["-P", "-L", "1", "-x", "-n"] + (columns ? NettopParser.columnArguments : [])
        let output = Self.run(arguments: arguments, timeout: 8)
        let parsed = output.flatMap(NettopParser.parse)
        lock.lock()
        guard token == generation else { lock.unlock(); return }
        defer {
            running = false
            lock.unlock()
        }
        guard let parsed else {
            failures += 1
            if columns && failures >= 2 && !succeeded {
                useColumnArguments = false
                failures = 0
            } else if failures >= 3 && !succeeded {
                disabled = true
            }
            return
        }
        failures = 0
        succeeded = true
        // PID 在两轮之间退出或复用时，绝不沿用旧实例的累计值。暂停后保留总量但不补差。
        let uid = getuid()
        var live = Set<Int32>()
        var zero = Set<Int32>()
        var seesOthers = false
        for (id, owner) in processes {
            let reported = parsed[id.pid] != nil
            if reported && owner != uid { seesOthers = true }
            let same = identities[id.pid] == id
            if same { live.insert(id.pid) }
            guard reported, sampleTime != nil else { continue }
            // 已知该实例还没联网，或确定它在上一次成功读取后才启动，才可以从零累计。
            if same && !lastPIDs.contains(id.pid) && (owner == uid || sawOtherUsers) {
                zero.insert(id.pid)
            } else if !same, let lastReadEnd, id.startDate > lastReadEnd {
                zero.insert(id.pid)
            }
        }
        inAcc.retain(live); outAcc.retain(live)
        packetsInAcc.retain(live); packetsOutAcc.retain(live)
        inAcc.update(parsed.mapValues(\.bytesIn), previouslyZero: zero)
        outAcc.update(parsed.mapValues(\.bytesOut), previouslyZero: zero)
        let withPackets = (columns && parsed.isEmpty) || (!parsed.isEmpty && parsed.values.allSatisfy { $0.packetsIn != nil && $0.packetsOut != nil })
        if withPackets {
            let packetZero = hasPackets ? zero : []
            packetsInAcc.update(parsed.mapValues { $0.packetsIn ?? 0 }, previouslyZero: packetZero)
            packetsOutAcc.update(parsed.mapValues { $0.packetsOut ?? 0 }, previouslyZero: packetZero)
        }
        identities = current
        lastReadEnd = Date()
        sawOtherUsers = seesOthers
        hasPackets = withPackets
        lastPIDs = Set(parsed.keys)
        sampleTime = startedAt
    }

    /// 运行一次 nettop，超时则结束它。返回标准输出文本。
    static func run(arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { if process.isRunning { process.terminate() } }
        timer.resume()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// 删除已经不存在的 PID。
    public func retain(pids: Set<Int32>) {
        lock.lock()
        inAcc.retain(pids)
        outAcc.retain(pids)
        packetsInAcc.retain(pids)
        packetsOutAcc.retain(pids)
        lock.unlock()
    }
}

// MARK: - 逐进程 GPU 时间

/// 逐进程 GPU 时间。GPU 驱动（Apple 芯片的 AGX）为每个使用 GPU 的进程创建一个 IOAccelerator
/// 用户客户端，其 IORegistry 属性 `AppUsage` 中的 `accumulatedGPUTime`（纳秒）是驱动统计的
/// 累计 GPU 时间；`IOUserClientCreator` 为「pid 123, 进程名」。这些键没有公开文档，读不到时
/// 返回 nil，界面显示「不支持」。读取 IORegistry 不需要任何权限。
public enum GPUClientSampler {
    public static func sample() -> [Int32: UInt64]? {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: [Int32: UInt64] = [:]
        var sawUsageKey = false
        var accelerator = IOIteratorNext(iterator)
        while accelerator != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS {
                var child = IOIteratorNext(children)
                while child != 0 {
                    if let usage = IOKitUtil.property(child, "AppUsage") as? [[String: Any]] {
                        sawUsageKey = true
                        if let creator = IOKitUtil.property(child, "IOUserClientCreator") as? String,
                           let pid = pid(fromCreator: creator) {
                            let total = usage.reduce(UInt64(0)) { acc, entry in
                                acc &+ ((entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0)
                            }
                            result[pid, default: 0] &+= total
                        }
                    }
                    IOObjectRelease(child)
                    child = IOIteratorNext(children)
                }
                IOObjectRelease(children)
            }
            IOObjectRelease(accelerator)
            accelerator = IOIteratorNext(iterator)
        }
        return sawUsageKey ? result : nil
    }

    /// 「pid 123, WindowServer」→ 123。
    public static func pid(fromCreator text: String) -> Int32? {
        guard text.hasPrefix("pid ") else { return nil }
        let rest = text.dropFirst(4)
        let digits = rest.prefix { $0.isNumber }
        return Int32(digits)
    }
}

// MARK: - 阻止睡眠

/// 电源管理断言（IOPMCopyAssertionsByProcess，公开 API）：哪些进程正在阻止系统或显示器睡眠。
public enum PowerAssertions {
    static let sleepPreventingTypes: Set<String> = [
        "PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion",
        "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion",
    ]

    /// PID → 断言描述（「类型：名称」）。读取失败返回 nil。
    public static func byProcess() -> [Int32: [String]]? {
        var ref: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&ref) == kIOReturnSuccess, let dict = ref?.takeRetainedValue() as? [NSNumber: Any] else {
            return nil
        }
        var result: [Int32: [String]] = [:]
        for (key, value) in dict {
            guard let list = value as? [[String: Any]] else { continue }
            let names: [String] = list.compactMap { a in
                guard let type = a["AssertType"] as? String, sleepPreventingTypes.contains(type) else { return nil }
                if let level = (a["AssertLevel"] as? NSNumber)?.intValue, level == 0 { return nil }
                let name = (a["AssertName"] as? String) ?? ""
                return name.isEmpty ? type : L("\(type)：\(name)")
            }
            if !names.isEmpty { result[key.int32Value] = names }
        }
        return result
    }
}

// MARK: - 有窗口的进程

public enum WindowOwners {
    /// 屏幕上有普通窗口（第 0 层）的进程。只读取窗口所属 PID，不读取窗口标题或内容，
    /// 不需要「屏幕录制」权限。
    public static func pids() -> Set<Int32>? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var result = Set<Int32>()
        for w in list {
            guard let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer == 0 { result.insert(pid) }
        }
        return result
    }
}

// MARK: - 沙盒

/// 可执行文件的代码签名中是否带 `com.apple.security.app-sandbox` 权利。按路径缓存；
/// 每次最多解析少量新路径，避免首次采样卡顿。
public final class SandboxCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSNumber>()

    public init() {
        cache.countLimit = 2048
    }

    public func lookup(_ path: String?, budget: inout Int) -> Measured<Bool> {
        guard let path, !path.isEmpty else { return .unavailable }
        let key = path as NSString
        if let cached = cache.object(forKey: key) { return .value(cached.boolValue) }
        guard budget > 0 else { return .pending }
        budget -= 1
        let value = Self.isSandboxed(path)
        cache.setObject(NSNumber(value: value), forKey: key)
        return .value(value)
    }

    static func isSandboxed(_ path: String) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path, isDirectory: false) as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            return false
        }
        var infoRef: CFDictionary?
        // EntitlementsDict 属于基础信息，逐进程查询无需构造证书链和指定要求。
        guard SecCodeCopySigningInformation(code, [], &infoRef) == errSecSuccess,
              let info = infoRef as NSDictionary?,
              let entitlements = info[kSecCodeInfoEntitlementsDict] as? NSDictionary else {
            return false
        }
        return (entitlements["com.apple.security.app-sandbox"] as? Bool) == true
    }
}

// MARK: - 电池

public enum PowerSources {
    /// 仅读电源报告，调用方在后台按需运行。报告还包含设备信息，只保留所需字段。
    public static func healthReport() -> BatteryHealthReport? {
        guard let output = ToolRunner.output(executable: "/usr/sbin/system_profiler",
                                             arguments: ["SPPowerDataType", "-json"], timeout: 12) else { return nil }
        return BatteryHealthReport.parse(Data(output.utf8))
    }

    public static func battery() -> Measured<BatteryStatus> {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return .unavailable
        }
        for ps in list {
            guard let description = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let battery = BatteryStatus.from(description: description, smartBattery: smartBatteryProperties(),
                                                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled) {
                return .value(battery)
            }
        }
        return .unsupported
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var service: io_service_t = 0
    nonisolated(unsafe) private static var changed = true
    nonisolated(unsafe) private static var observing = false

    /// 订阅电源变化（插拔电源、开始或停止充电、电量变化）。系统发通知后，下一轮采样立即重读电池，
    /// 不用等定期刷新。在主线程调用。
    public static func startObserving() {
        lock.lock()
        defer { lock.unlock() }
        guard !observing else { return }
        observing = true
        let callback: IOPowerSourceCallbackType = { _ in PowerSources.markChanged() }
        if let source = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    static func markChanged() {
        lock.lock()
        changed = true
        lock.unlock()
    }

    /// 自上次调用以来电源状态是否变过。
    public static func consumeChange() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let c = changed
        changed = false
        return c
    }

    /// 电池控制器（IORegistry 里的 AppleSmartBattery）的几项属性：是否接着电源、实际电流、电压、循环次数、温度。
    /// 只读取需要的键，不复制整个属性表（其中有很大的历史数据）。
    static func smartBatteryProperties() -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service == 0 { return nil }
        }
        var properties: [String: Any] = [:]
        for key in BatteryStatus.smartBatteryKeys {
            if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                properties[key] = value
            }
        }
        if properties.isEmpty {
            IOObjectRelease(service)
            service = 0
            return nil
        }
        return properties
    }
}

// MARK: - 逐进程端口（进程表的「端口」列）

/// 读取进程监听的端口和已建立的 TCP 连接数。与不加 sudo 的 `lsof -i` 同源（libproc），
/// 只能读当前用户自己的进程；其他用户的进程返回「无权限」。
public enum PortScanner {
    public static func scan(pid: Int32) -> Measured<ProcessPorts> {
        errno = 0
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        if needed <= 0 {
            if errno == 0 { return .value(.empty) }
            return .withoutValue(ProcessSampler.status(forErrno: errno))
        }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let bytes = Int32(fds.count * stride)
        errno = 0
        let used = fds.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, bytes)
        }
        if used <= 0 {
            if errno == 0 { return .value(.empty) }
            return .withoutValue(ProcessSampler.status(forErrno: errno))
        }
        var listening: [ListeningPort] = []
        var established = 0
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        for fd in fds.prefix(Int(used) / stride) where Int32(fd.proc_fdtype) == PROX_FDTYPE_SOCKET {
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { continue }
            let psi = info.psi
            guard psi.soi_family == AF_INET || psi.soi_family == AF_INET6 else { continue }
            // soi_kind：1 = SOCKINFO_IN，2 = SOCKINFO_TCP（sys/proc_info.h）。
            switch psi.soi_kind {
            case 2:
                let tcp = psi.soi_proto.pri_tcp
                switch tcp.tcpsi_state {
                case 1: // TSI_S_LISTEN
                    let ini = tcp.tcpsi_ini
                    listening.append(ListeningPort(
                        transport: .tcp,
                        port: ProcessInspection.port(ini.insi_lport),
                        address: ListeningPort.displayAddress(ProcessInspection.address(ini, local: true))
                    ))
                case 4: // TSI_S_ESTABLISHED
                    established += 1
                default:
                    break
                }
            case 1 where psi.soi_protocol == IPPROTO_UDP:
                // 没有连接对端、绑定了本地端口的 UDP 套接字才算在监听。
                let ini = psi.soi_proto.pri_in
                let local = ProcessInspection.port(ini.insi_lport)
                if local != 0 && ProcessInspection.port(ini.insi_fport) == 0 {
                    listening.append(ListeningPort(
                        transport: .udp,
                        port: local,
                        address: ListeningPort.displayAddress(ProcessInspection.address(ini, local: true))
                    ))
                }
            default:
                break
            }
        }
        return .value(ProcessPorts(listening: listening, establishedTCP: established))
    }
}

// MARK: - 打开的文件和端口、内存构成（检查器按需读取）

public enum ProcessInspection {
    /// 列出进程打开的文件描述符。只能读取当前用户自己的进程。
    public static func openFiles(pid: Int32) -> Result<[OpenFileEntry], MeasurementStatusError> {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return .failure(MeasurementStatusError(status: ProcessSampler.status(forErrno: errno))) }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let bytes = Int32(fds.count * stride)
        let used = fds.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, bytes)
        }
        guard used > 0 else { return .failure(MeasurementStatusError(status: ProcessSampler.status(forErrno: errno))) }
        var result: [OpenFileEntry] = []
        for fd in fds.prefix(Int(used) / stride) {
            result.append(describe(pid: pid, fd: fd.proc_fd, type: Int32(fd.proc_fdtype)))
        }
        return .success(result)
    }

    static func describe(pid: Int32, fd: Int32, type: Int32) -> OpenFileEntry {
        switch type {
        case PROX_FDTYPE_VNODE:
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            if proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size {
                let path = CStringTuple.string(info.pvip.vip_path)
                let mode = Int32(info.pvip.vip_vi.vi_stat.vst_mode) & Int32(S_IFMT)
                return OpenFileEntry(fd: fd, kind: mode == Int32(S_IFDIR) ? .directory : .file, detail: path)
            }
            return OpenFileEntry(fd: fd, kind: .file, detail: "")
        case PROX_FDTYPE_SOCKET:
            return describeSocket(pid: pid, fd: fd)
        case PROX_FDTYPE_PIPE:
            return OpenFileEntry(fd: fd, kind: .pipe, detail: "")
        case PROX_FDTYPE_KQUEUE:
            return OpenFileEntry(fd: fd, kind: .kqueue, detail: "")
        default:
            return OpenFileEntry(fd: fd, kind: .other, detail: "")
        }
    }

    static func describeSocket(pid: Int32, fd: Int32) -> OpenFileEntry {
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &info, size) == size else {
            return OpenFileEntry(fd: fd, kind: .socketOther, detail: "")
        }
        let psi = info.psi
        // soi_kind：1 = SOCKINFO_IN，2 = SOCKINFO_TCP，3 = SOCKINFO_UN（sys/proc_info.h）。
        switch psi.soi_kind {
        case 2:
            let tcp = psi.soi_proto.pri_tcp
            let text = endpoints(tcp.tcpsi_ini) + " (" + tcpState(tcp.tcpsi_state) + ")"
            return OpenFileEntry(fd: fd, kind: .socketTCP, detail: text)
        case 1:
            let kind: OpenFileEntry.Kind = psi.soi_protocol == IPPROTO_UDP ? .socketUDP : .socketOther
            return OpenFileEntry(fd: fd, kind: kind, detail: endpoints(psi.soi_proto.pri_in))
        case 3:
            let path = CStringTuple.string(psi.soi_proto.pri_un.unsi_addr.ua_sun.sun_path)
            return OpenFileEntry(fd: fd, kind: .socketUnix, detail: path)
        default:
            return OpenFileEntry(fd: fd, kind: .socketOther, detail: L("协议族 \(psi.soi_family)"))
        }
    }

    static func endpoints(_ ini: in_sockinfo) -> String {
        let local = address(ini, local: true) + ":" + String(port(ini.insi_lport))
        let remotePort = port(ini.insi_fport)
        if remotePort == 0 { return local }
        return local + " → " + address(ini, local: false) + ":" + String(remotePort)
    }

    static func port(_ value: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: value))
    }

    static func address(_ ini: in_sockinfo, local: Bool) -> String {
        // insi_vflag：0x1 = IPv4，0x2 = IPv6。
        if ini.insi_vflag & 0x2 != 0 {
            var addr = local ? ini.insi_laddr.ina_6 : ini.insi_faddr.ina_6
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count))
            return "[" + String(cString: buffer) + "]"
        }
        var addr = local ? ini.insi_laddr.ina_46.i46a_addr4 : ini.insi_faddr.ina_46.i46a_addr4
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count))
        return String(cString: buffer)
    }

    static func tcpState(_ state: Int32) -> String {
        let names = ["CLOSED", "LISTEN", "SYN_SENT", "SYN_RECEIVED", "ESTABLISHED", "CLOSE_WAIT", "FIN_WAIT_1", "CLOSING", "LAST_ACK", "FIN_WAIT_2", "TIME_WAIT"]
        return state >= 0 && Int(state) < names.count ? names[Int(state)] : L("状态 \(state)")
    }

    /// 逐个内存区域统计私有 / 共享内存。只能读取当前用户自己的进程；开销较大，只按需调用。
    public static func memoryBreakdown(pid: Int32) -> Result<ProcessMemoryBreakdown, MeasurementStatusError> {
        let pageSize = UInt64(getpagesize())
        var address: UInt64 = 0
        var info = proc_regioninfo()
        let size = Int32(MemoryLayout<proc_regioninfo>.size)
        var privateBytes: UInt64 = 0
        var sharedBytes: UInt64 = 0
        var residentBytes: UInt64 = 0
        var virtualBytes: UInt64 = 0
        var count = 0
        while count < 500_000 {
            let r = proc_pidinfo(pid, PROC_PIDREGIONINFO, address, &info, size)
            if r != size {
                if count == 0 { return .failure(MeasurementStatusError(status: ProcessSampler.status(forErrno: errno))) }
                break
            }
            count += 1
            privateBytes &+= UInt64(info.pri_private_pages_resident) &* pageSize
            sharedBytes &+= UInt64(info.pri_shared_pages_resident) &* pageSize
            residentBytes &+= UInt64(info.pri_pages_resident) &* pageSize
            virtualBytes &+= info.pri_size
            let next = info.pri_address &+ info.pri_size
            if next <= address { break }
            address = next
        }
        return .success(ProcessMemoryBreakdown(privateBytes: privateBytes, sharedBytes: sharedBytes, residentBytes: residentBytes, virtualBytes: virtualBytes, regionCount: count))
    }
}

/// 把 MeasurementStatus 包装成 Error，便于用 Result 传递。
public struct MeasurementStatusError: Error, Sendable, Equatable {
    public var status: MeasurementStatus
    public init(status: MeasurementStatus) { self.status = status }
}

// MARK: - 内容缓存

public enum ContentCacheStatus {
    /// 运行 `/usr/bin/AssetCacheManagerUtil status -j`（只读）并返回结果字典。
    public static func read() -> Result<[String: Any], Error> {
        let tool = "/usr/bin/AssetCacheManagerUtil"
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            return .failure(LaunchdReader.ReadError.launchctlFailed(L("系统中没有 AssetCacheManagerUtil")))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-j", "status"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failure(error) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(LaunchdReader.ReadError.launchctlFailed(L("无法解析内容缓存状态（退出码 \(process.terminationStatus)）")))
        }
        if let result = object["result"] as? [String: Any] { return .success(result) }
        return .success(object)
    }
}
