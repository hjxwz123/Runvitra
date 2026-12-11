import Foundation
import RunvitraCore

/// 一轮采样的结果。
public struct SamplingResult: Sendable {
    public var date: Date
    /// 与上一轮之间的秒数；第一轮为 0。
    public var interval: TimeInterval
    public var sequence: Int
    public var processes: [ProcessRecord]
    public var apps: [AppDescriptor]
    public var system: SystemMetrics
    /// 本轮采样耗时（秒），用于自检。
    public var duration: TimeInterval
    /// 本轮是否采了逐进程数据。后台不需要时只采整机指标，`processes` 为空。
    public var processesSampled: Bool
}

/// 采样档位：哪些数据源要读、多久读一次。
///
/// 主窗口打开时读全部数据源，但费电的来源（nettop、top、端口扫描、GPU 客户端、窗口列表）
/// 只按各自的间隔读，正在看的视图需要时才加快；主窗口关闭后只读整机指标，
/// 应用历史、提醒或菜单栏面板需要时才读逐进程数据。
public struct SamplingProfile: Sendable, Equatable {
    /// 逐进程采样（libproc）。
    public var processes: Bool
    /// 逐进程网络（nettop）的间隔；nil 表示不读。
    public var networkInterval: TimeInterval?
    /// top（被压缩内存、Mach 端口、其他用户进程的 CPU 和内存）的间隔；nil 表示不读。
    public var topInterval: TimeInterval?
    /// 需要 top 的能耗分数（能耗视图）。
    public var topPower: Bool
    /// GPU 客户端、电源断言、窗口归属的间隔；nil 表示不读。
    public var detailInterval: TimeInterval?
    /// 监听端口（扫描自己进程的文件描述符）的间隔；nil 表示不读。
    public var portInterval: TimeInterval?

    public init(processes: Bool, networkInterval: TimeInterval?, topInterval: TimeInterval?, topPower: Bool,
                detailInterval: TimeInterval?, portInterval: TimeInterval?) {
        self.processes = processes
        self.networkInterval = networkInterval
        self.topInterval = topInterval
        self.topPower = topPower
        self.detailInterval = detailInterval
        self.portInterval = portInterval
    }

    /// 只采整机指标。
    public static let systemOnly = SamplingProfile(processes: false, networkInterval: nil, topInterval: nil, topPower: false,
                                                   detailInterval: nil, portInterval: nil)
}

/// 在后台串行队列上定时采样，结果交给主线程。
///
/// 采样只读取系统数据，不需要任何特权。暂停后再恢复时会清空差值基准，
/// 第一轮速率重新进入「等待采样」，不会把暂停期间的用量算进一个采样间隔里。
public final class SamplingService: @unchecked Sendable {
    public typealias Handler = @MainActor (SamplingResult) -> Void

    private let queue = DispatchQueue(label: "Runvitra.sampling", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let handler: Handler

    // 以下只在 queue 上访问。
    private var processSampler: ProcessSampler?
    private var systemSampler: SystemSampler?
    private var diskSampler: DiskSampler?
    private var networkSampler: NetworkSampler?
    private var gpuSampler: GPUSampler?
    private let nettop = NettopMonitor()
    private let top = TopMonitor()
    private let sandbox = SandboxCache()
    private let ownUID = getuid()
    private var profile = SamplingProfile(processes: true, networkInterval: 5, topInterval: 6, topPower: false,
                                          detailInterval: 4, portInterval: 10)
    /// 上一轮没有采逐进程数据：下一次采时清空差值基准，不把中间这段时间算成一个采样间隔。
    private var processesSkipped = false
    /// 端口缓存：按档位的间隔重新扫描自己的进程；其他用户的进程读一次（无权限）后不再重复读。
    private var portCache: [ProcessIdentity: Measured<ProcessPorts>] = [:]
    private var lastPortScan: TimeInterval = -.infinity
    /// GPU 客户端、电源断言、窗口归属：按档位的间隔读，中间沿用。
    private var gpuClients: [Int32: UInt64]?
    private var gpuClientsTime: TimeInterval?
    private var assertions: [Int32: [String]]?
    private var windowOwners: Set<Int32>?
    private var lastDetailRead: TimeInterval = -.infinity
    /// 电池：电源变化时立即重读，否则每 10 秒读一次。
    private var battery: Measured<BatteryStatus> = .pending
    private var lastBatteryRead: TimeInterval = -.infinity
    private var bootDate: Date?
    /// 手动刷新的这一轮：不管档位，所有数据源都读一次。
    private var forceFullRead = false
    private var processEngine = ProcessMetricsEngine()
    private var systemEngine = SystemMetricsEngine()
    private var lastTimestamp: TimeInterval?
    private var sequence = 0

    public init(handler: @escaping Handler) {
        self.handler = handler
        DispatchQueue.main.async { PowerSources.startObserving() }
    }

    /// 改变采样档位。下一轮生效。
    public func setProfile(_ profile: SamplingProfile) {
        queue.async { [weak self] in
            guard let self, self.profile != profile else { return }
            let old = self.profile
            self.profile = profile
            if let n = profile.networkInterval { self.nettop.configure(interval: n) }
            if let t = profile.topInterval { self.top.configure(interval: t, wantsPower: profile.topPower) }
            // 刚切到需要更快数据的视图：下一轮就读，不等满旧的间隔。
            if (profile.portInterval ?? .infinity) < (old.portInterval ?? .infinity) { self.lastPortScan = -.infinity }
            if (profile.detailInterval ?? .infinity) < (old.detailInterval ?? .infinity) { self.lastDetailRead = -.infinity }
        }
    }

    deinit {
        timer?.cancel()
    }

    /// 开始或以新间隔继续采样。立即采样一次。
    public func start(interval: TimeInterval) {
        queue.async { [weak self] in
            guard let self else { return }
            let wasStopped = self.timer == nil
            self.timer?.cancel()
            if wasStopped {
                self.processEngine.reset()
                self.systemEngine.reset()
                self.lastTimestamp = nil
            }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            // 给系统 10% 的余量合并定时器唤醒，省电。
            let repeating = max(0.25, interval)
            t.schedule(deadline: .now(), repeating: repeating, leeway: .milliseconds(Int(repeating * 100)))
            t.setEventHandler { [weak self] in self?.tick() }
            self.timer = t
            t.resume()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
        }
    }

    /// 立即刷新一次（暂停时也可以用）：这一轮重读所有按间隔读取的数据源。
    public func sampleOnce() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lastPortScan = -.infinity
            self.lastDetailRead = -.infinity
            self.lastBatteryRead = -.infinity
            self.forceFullRead = true
            self.tick()
            self.forceFullRead = false
        }
    }

    private func tick() {
        let started = ProcessInfo.processInfo.systemUptime
        if processSampler == nil {
            processSampler = ProcessSampler()
            systemSampler = SystemSampler()
            diskSampler = DiskSampler()
            networkSampler = NetworkSampler()
            gpuSampler = GPUSampler()
        }
        guard let processSampler, let systemSampler, let diskSampler, let networkSampler, let gpuSampler else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let ticks = systemSampler.cpuTicks()
        let apps = RunningApps.descriptors()
        var records: [ProcessRecord] = []
        let sampleProcesses = profile.processes || forceFullRead
        if sampleProcesses {
            if processesSkipped {
                processEngine.reset()
                processesSkipped = false
            }
            var rawProcesses = processSampler.sample()
            enrich(&rawProcesses, now: now)
            records = processEngine.ingest(rawProcesses, timestamp: now) { UserDirectory.shared.name(for: $0) }
            if profile.topInterval != nil {
                let topSnapshot = top.snapshot()
                TopMerge.apply(topSnapshot.stats, status: topSnapshot.status, to: &records)
            } else {
                TopMerge.apply(nil, status: .pending, to: &records)
            }
        } else {
            processesSkipped = true
        }

        if PowerSources.consumeChange() || now - lastBatteryRead >= 10 {
            battery = PowerSources.battery()
            lastBatteryRead = now
        }
        if bootDate == nil { bootDate = Sysctl.bootDate() }
        let rawSystem = SystemRawSample(
            cpuTicks: ticks,
            memory: systemSampler.memory(),
            disks: diskSampler.sample(),
            interfaces: networkSampler.sample(),
            gpus: gpuSampler.sample(),
            loadAverage: systemSampler.loadAverage(),
            bootDate: bootDate,
            battery: battery
        )
        let system = systemEngine.ingest(rawSystem, timestamp: now)

        let interval = lastTimestamp.map { now - $0 } ?? 0
        lastTimestamp = now
        sequence += 1

        let result = SamplingResult(
            date: Date(),
            interval: interval,
            sequence: sequence,
            processes: records,
            apps: apps,
            system: system,
            duration: ProcessInfo.processInfo.systemUptime - started,
            processesSampled: sampleProcesses
        )
        let handler = self.handler
        Task { @MainActor in handler(result) }
    }

    /// 补充来自其他数据源的逐进程指标：网络字节和包数（nettop）、GPU 时间、阻止睡眠、窗口、沙盒、端口。
    /// 被压缩内存、Mach 端口数等来自 top 的数据在计算速率之后合并（见 `TopMerge`）。
    private func enrich(_ samples: inout [RawProcessSample], now: TimeInterval) {
        let uidByPID = Dictionary(samples.map { ($0.identity.pid, $0.uid) }, uniquingKeysWith: { a, _ in a })
        let readNetwork = profile.networkInterval != nil
        let net = readNetwork ? nettop.snapshot()
            : NettopMonitor.Snapshot(bytesIn: [:], bytesOut: [:], packetsIn: [:], packetsOut: [:], hasPackets: false,
                                     status: .pending, reportedPIDs: [])
        let netSeesOthers = net.reportedPIDs.contains { uidByPID[$0].map { $0 != ownUID } ?? false }
        let readDetails = profile.detailInterval != nil || forceFullRead
        if readDetails, now - lastDetailRead >= (profile.detailInterval ?? 0) - 0.05 {
            lastDetailRead = now
            gpuClients = GPUClientSampler.sample()
            gpuClientsTime = now
            assertions = PowerAssertions.byProcess()
            windowOwners = WindowOwners.pids()
        }
        let gpu = gpuClients
        let assertions = self.assertions
        let windows = windowOwners
        var sandboxBudget = readDetails ? 40 : 0
        let readPorts = profile.portInterval != nil || forceFullRead
        var rescanPorts = false
        if readPorts, now - lastPortScan >= (profile.portInterval ?? 0) - 0.05 {
            rescanPorts = true
            lastPortScan = now
        }
        var nextPorts: [ProcessIdentity: Measured<ProcessPorts>] = [:]
        nextPorts.reserveCapacity(samples.count)

        for i in samples.indices {
            let pid = samples[i].identity.pid
            let isOwn = samples[i].uid == ownUID
            var x = samples[i].extras

            if let status = net.status {
                x.networkBytesIn = .withoutValue(status)
                x.networkBytesOut = .withoutValue(status)
                x.networkPacketsIn = .withoutValue(status)
                x.networkPacketsOut = .withoutValue(status)
            } else if net.bytesIn[pid] != nil || isOwn || netSeesOthers {
                // nettop 没有列出的进程没有网络连接，记为 0。
                x.networkSampleTime = net.sampleTime
                x.networkBytesIn = .value(net.bytesIn[pid] ?? 0)
                x.networkBytesOut = .value(net.bytesOut[pid] ?? 0)
                if net.hasPackets {
                    x.networkPacketsIn = .value(net.packetsIn[pid] ?? 0)
                    x.networkPacketsOut = .value(net.packetsOut[pid] ?? 0)
                }
            } else {
                x.networkBytesIn = .denied
                x.networkBytesOut = .denied
                x.networkPacketsIn = .denied
                x.networkPacketsOut = .denied
            }

            if let gpu {
                // 没有 GPU 用户客户端的进程不可能提交 GPU 工作，记为 0。
                x.gpuTimeNanos = .value(gpu[pid] ?? 0)
                x.gpuSampleTime = gpuClientsTime
            } else if !readDetails {
                x.gpuTimeNanos = .pending
            }
            if let assertions {
                x.sleepAssertions = .value(assertions[pid] ?? [])
            } else {
                x.sleepAssertions = readDetails ? .unavailable : .pending
            }
            if let windows {
                x.hasWindows = .value(windows.contains(pid))
            }
            x.sandboxed = sandbox.lookup(samples[i].executablePath, budget: &sandboxBudget)

            let identity = samples[i].identity
            let cached = portCache[identity]
            let ports: Measured<ProcessPorts>
            if !readPorts {
                ports = cached ?? .pending
            } else if let cached, !rescanPorts || cached.status == .denied {
                ports = cached
            } else if !rescanPorts && isOwn {
                // 新进程：等下一次整体扫描，不在每轮里零散地扫。
                ports = .pending
            } else {
                ports = PortScanner.scan(pid: pid)
            }
            nextPorts[identity] = ports
            x.ports = ports
            samples[i].extras = x
        }
        portCache = nextPorts
        nettop.retain(pids: Set(uidByPID.keys))
    }
}
