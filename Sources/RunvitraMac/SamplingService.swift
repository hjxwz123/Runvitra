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
    public var webKitHosts: [ProcessIdentity: ProcessIdentity]
    public var system: SystemMetrics
    /// 本轮采样耗时（秒），用于自检。
    public var duration: TimeInterval
    /// 本轮是否包含逐进程数据；显式使用整机档位时为 false。
    public var processesSampled: Bool
    /// 单调时钟上的采样边界；后台工具可能多轮沿用同一个读数。
    public var sampledAt: TimeInterval
    public var networkSampleTime: TimeInterval?
    public var topSampleTime: TimeInterval?
}

/// 采样档位：哪些数据源要读、多久读一次。
///
/// 应用在所有页面和后台都采集逐进程数据。nettop、top、端口扫描、GPU 客户端和窗口列表
/// 保持各自的间隔；历史写入和窗口可见性不参与是否采集的判断。
public struct SamplingProfile: Sendable, Equatable {
    /// 逐进程采样（libproc）。
    public var processes: Bool
    /// 线程、虚拟地址空间和内核计数器需要单独的 PROC_PIDTASKINFO 调用。
    public var taskInfo: Bool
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
                detailInterval: TimeInterval?, portInterval: TimeInterval?, taskInfo: Bool = true) {
        self.processes = processes
        self.taskInfo = taskInfo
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
    private var samplingInterval: TimeInterval = 0
    private let handler: Handler

    // 以下只在 queue 上访问。
    private var runningApps = RunningApps.DescriptorCache()
    private var processSampler: ProcessSampler?
    private var systemSampler: SystemSampler?
    private var diskSampler: DiskSampler?
    private var networkSampler: NetworkSampler?
    private var gpuSampler: GPUSampler?
    private let nettop = NettopMonitor()
    private let top = TopMonitor()
    private let sandbox = SandboxCache()
    private let details = ProcessEnrichment()
    private var topDeltas = TopTimeDeltas()
    private var profile = SamplingProfile(processes: true, networkInterval: 5, topInterval: 6, topPower: false,
                                          detailInterval: 4, portInterval: 10)
    /// 上一轮没有采逐进程数据：下一次采时清空差值基准，不把中间这段时间算成一个采样间隔。
    private var processesSkipped = false
    /// 电池：电源变化时立即重读，否则每 10 秒读一次。
    private var battery: Measured<BatteryStatus> = .pending
    private var lastBatteryRead: TimeInterval = -.infinity
    private var bootDate: Date?
    private let manualQueue = DispatchQueue(label: "Runvitra.manual", qos: .userInitiated)
    private var pausedRefreshID: UUID?
    private var refreshCompletions: [@MainActor @Sendable () -> Void] = []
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
            if let t = profile.topInterval {
                self.top.configure(interval: profile.topPower ? t : max(t, self.samplingInterval), wantsPower: profile.topPower)
                // 立即启动第一份基准表；不等待下一次界面刷新，不在用户暂停时启动。
                if self.timer != nil && profile.topPower && !old.topPower {
                    _ = self.top.snapshot(allowPowerStream: true)
                }
            } else {
                self.top.stopStream()
            }
            // 刚切到需要更快数据的视图：下一轮就读，不等满旧的间隔。
            if (profile.portInterval ?? .infinity) < (old.portInterval ?? .infinity) { self.details.lastPortScan = -.infinity }
            if (profile.detailInterval ?? .infinity) < (old.detailInterval ?? .infinity) { self.details.lastDetailRead = -.infinity }
        }
    }

    deinit {
        timer?.cancel()
        top.stopStream()
    }

    /// 开始或以新间隔继续采样。立即采样一次。
    public func start(interval: TimeInterval) {
        queue.async { [weak self] in
            guard let self else { return }
            let wasStopped = self.timer == nil
            self.timer?.cancel()
            if wasStopped {
                self.pausedRefreshID = nil
                self.processEngine.reset()
                self.topDeltas = TopTimeDeltas()
                self.details.lastDetailRead = -.infinity
                self.details.lastPortScan = -.infinity
                self.systemEngine.reset()
                self.lastTimestamp = nil
            }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            // 给系统 10% 的余量合并定时器唤醒，省电。
            let repeating = max(0.25, interval)
            self.samplingInterval = repeating
            if let interval = self.profile.topInterval {
                self.top.configure(interval: self.profile.topPower ? interval : max(interval, repeating), wantsPower: self.profile.topPower)
            }
            t.schedule(deadline: .now(), repeating: repeating, leeway: .milliseconds(Int(repeating * 100)))
            t.setEventHandler { [weak self] in
                autoreleasepool { self?.tick() }
            }
            self.timer = t
            t.resume()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
            self?.pausedRefreshID = nil
            self?.top.reset()
            self?.nettop.resetBaseline()
        }
    }

    /// 定时采样时立即加采一轮；暂停时必须等工具读完再发布，否则不会有下一轮取回结果。
    public func sampleOnce(completion: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            if let completion { self.refreshCompletions.append(completion) }
            if self.timer == nil {
                self.refreshWhilePaused()
            } else {
                autoreleasepool { self.tick(forceFullRead: true) }
            }
        }
    }

    private struct ManualRead: Sendable {
        let network: NettopMonitor.Snapshot
        let top: TopMonitor.Snapshot
    }

    /// 合并连按的刷新请求。用独立的短采样窗口计算速率，绝不把暂停时段当作采样区间。
    /// 工具在另一队列等待；恢复更新时不阻塞定时器，未完成的回调由首轮实时快照接手。
    private func refreshWhilePaused() {
        guard pausedRefreshID == nil else { return }
        let id = UUID()
        pausedRefreshID = id
        let network = nettop.oneShotCopy()
        manualQueue.async { [weak self] in
            guard let self, self.queue.sync(execute: { self.pausedRefreshID == id }) else { return }
            let first = network.readOnce()
            let primed = self.queue.sync {
                guard self.pausedRefreshID == id else { return false }
                self.primeManualRates(network: first)
                return true
            }
            guard primed else { return }
            let top = TopMonitor.readOnce()
            guard self.queue.sync(execute: { self.pausedRefreshID == id }) else { return }
            let read = ManualRead(network: network.readOnce(), top: top)
            self.queue.async {
                guard self.pausedRefreshID == id else { return }
                self.pausedRefreshID = nil
                autoreleasepool { self.tick(forceFullRead: true, manual: read) }
            }
        }
    }

    /// 只建立计数器基准，不增加序号、不发通知、不记历史。恢复定时采样时 start 会重新建基准。
    private func primeManualRates(network: NettopMonitor.Snapshot) {
        initializeSamplers()
        guard let processSampler, let systemSampler, let diskSampler, let networkSampler else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let system = SystemRawSample(cpuTicks: systemSampler.cpuTicks(), memory: .pending,
                                     disks: diskSampler.sample(), interfaces: networkSampler.sample(),
                                     gpus: [], loadAverage: nil, bootDate: nil)
        _ = systemEngine.ingest(system, timestamp: now)
        var processes = processSampler.sample(includeTaskInfo: false)
        var baseline = SamplingProfile.systemOnly
        baseline.detailInterval = 0 // GPU 时间也需要两次读数，不重复扫描端口。
        ProcessEnrichment().enrich(&processes, now: now, profile: baseline, net: network,
                                   sandbox: sandbox, forceFullRead: false)
        processEngine.reset()
        _ = processEngine.ingest(processes, timestamp: now) { _ in "" }
        lastTimestamp = now
    }

    /// 只在用户主动导出时使用独立读数和差值副本，不更改常规采样的时间、缓存或历史。
    public func exportSnapshot(_ completion: @escaping @MainActor @Sendable ([ProcessSection]) -> Void) {
        queue.async { [self] in
            let baseline = processEngine
            let network = nettop.oneShotCopy()
            let profile = self.profile
            let sandbox = self.sandbox
            DispatchQueue.global(qos: .userInitiated).async {
                let top = TopMonitor.readOnce()
                let net = network.readOnce()
                let now = ProcessInfo.processInfo.systemUptime
                let apps = RunningApps.descriptors()
                var samples = ProcessSampler().sample()
                ProcessEnrichment().enrich(&samples, now: now, profile: profile, net: net,
                                           sandbox: sandbox, forceFullRead: true, completeSandbox: true)
                var engine = baseline
                var records = engine.ingest(samples, timestamp: now) { UserDirectory.shared.name(for: $0) }
                TopMerge.apply(top.stats, status: top.status, to: &records, sampledAt: top.sampleDate)
                let sections = ProcessGrouper.group(records: records, apps: apps,
                                                    webKitHosts: RunningApps.webKitHosts(for: records))
                DispatchQueue.main.async { completion(sections) }
            }
        }
    }

    private func initializeSamplers() {
        if processSampler == nil {
            processSampler = ProcessSampler()
            systemSampler = SystemSampler()
            diskSampler = DiskSampler()
            networkSampler = NetworkSampler()
            gpuSampler = GPUSampler()
        }
    }

    private func tick(forceFullRead: Bool = false, manual: ManualRead? = nil) {
        let started = ProcessInfo.processInfo.systemUptime
        initializeSamplers()
        guard let processSampler, let systemSampler, let diskSampler, let networkSampler, let gpuSampler else { return }
        if forceFullRead {
            details.lastPortScan = -.infinity
            details.lastDetailRead = -.infinity
            lastBatteryRead = -.infinity
        }

        let now = ProcessInfo.processInfo.systemUptime
        let ticks = systemSampler.cpuTicks()
        let apps = runningApps.snapshot()
        var records: [ProcessRecord] = []
        var networkTime: TimeInterval?
        var topTime: TimeInterval?
        let sampleProcesses = profile.processes || forceFullRead
        if sampleProcesses {
            if processesSkipped {
                processEngine.reset()
                topDeltas = TopTimeDeltas()
                processesSkipped = false
            }
            var rawProcesses = processSampler.sample(includeTaskInfo: profile.taskInfo || forceFullRead)
            let readNetwork = profile.networkInterval != nil || forceFullRead
            let net = readNetwork ? (manual?.network ?? nettop.snapshot(force: forceFullRead, processes: rawProcesses))
                : NettopMonitor.Snapshot(bytesIn: [:], bytesOut: [:], packetsIn: [:], packetsOut: [:], hasPackets: false,
                                         status: .pending, reportedPIDs: [])
            networkTime = net.sampleTime
            details.enrich(&rawProcesses, now: now, profile: profile, net: net, sandbox: sandbox,
                           forceFullRead: forceFullRead, completeSandbox: manual != nil)
            records = processEngine.ingest(rawProcesses, timestamp: now) { UserDirectory.shared.name(for: $0) }
            if profile.topInterval != nil || forceFullRead {
                let source = manual?.top ?? top.snapshot(allowPowerStream: timer != nil, allowRegularStream: timer != nil)
                topTime = source.sampleTime
                TopMerge.apply(source.stats, status: source.status, to: &records, sampledAt: source.sampleDate, includePower: profile.topPower || manual != nil)
                if let topTime { topDeltas.apply(to: &records, sampleTime: topTime) }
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
            webKitHosts: RunningApps.webKitHosts(for: records),
            system: system,
            duration: ProcessInfo.processInfo.systemUptime - started,
            processesSampled: sampleProcesses, sampledAt: now, networkSampleTime: networkTime, topSampleTime: topTime
        )
        let handler = self.handler
        let completions = refreshCompletions
        refreshCompletions.removeAll()
        DispatchQueue.main.async {
            handler(result)
            for completion in completions { completion() }
        }
    }

}

/// 每个采样会话独享可变缓存；导出不会推进实时采集的下一次读取时间。
private final class ProcessEnrichment {
    private let ownUID = getuid()
    /// 端口缓存：按档位的间隔重新扫描自己的进程；其他用户的进程读一次（无权限）后不再重复读。
    private var portCache: [ProcessIdentity: Measured<ProcessPorts>] = [:]
    var lastPortScan: TimeInterval = -.infinity
    /// GPU 客户端、电源断言、窗口归属：按档位的间隔读，中间沿用。
    private var gpuClients: [Int32: UInt64]?
    private var gpuClientsTime: TimeInterval?
    private var assertions: [Int32: [String]]?
    private var windowOwners: Set<Int32>?
    var lastDetailRead: TimeInterval = -.infinity

    func enrich(_ samples: inout [RawProcessSample], now: TimeInterval, profile: SamplingProfile,
                net: NettopMonitor.Snapshot, sandbox: SandboxCache, forceFullRead: Bool, completeSandbox: Bool = false) {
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
        var sandboxBudget = completeSandbox ? samples.count : (readDetails ? 40 : 0)
        let readPorts = profile.portInterval != nil || forceFullRead
        let rescanPorts = readPorts && now - lastPortScan >= (profile.portInterval ?? 0) - 0.05
        if rescanPorts { lastPortScan = now }
        // 普通采样轮复用端口缓存。整轮扫描时再剔除退出的进程。
        if rescanPorts {
            let identities = Set(samples.map(\.identity))
            portCache = portCache.filter { identities.contains($0.key) }
        }

        for i in samples.indices {
            let pid = samples[i].identity.pid
            let isOwn = samples[i].uid == ownUID
            var x = samples[i].extras

            if let status = net.status {
                x.networkBytesIn = .withoutValue(status)
                x.networkBytesOut = .withoutValue(status)
                x.networkPacketsIn = .withoutValue(status)
                x.networkPacketsOut = .withoutValue(status)
            } else if let previous = net.identities[pid], previous != samples[i].identity {
                x.networkBytesIn = .pending
                x.networkBytesOut = .pending
                x.networkPacketsIn = .pending
                x.networkPacketsOut = .pending
            } else if net.bytesIn[pid] != nil || isOwn || net.seesOtherUsers {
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
            if readPorts && cached?.status != .denied && (rescanPorts || (cached == nil && !isOwn)) {
                let ports = PortScanner.scan(pid: pid)
                portCache[identity] = ports
                x.ports = ports
            } else {
                x.ports = cached ?? .pending
            }
            samples[i].extras = x
        }
    }
}
