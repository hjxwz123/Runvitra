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
    /// 端口缓存：每 2 秒重新扫描一次自己的进程；其他用户的进程读一次（无权限）后不再重复读。
    private var portCache: [ProcessIdentity: Measured<ProcessPorts>] = [:]
    private var lastPortScan: TimeInterval = -.infinity
    private var processEngine = ProcessMetricsEngine()
    private var systemEngine = SystemMetricsEngine()
    private var lastTimestamp: TimeInterval?
    private var sequence = 0

    public init(handler: @escaping Handler) {
        self.handler = handler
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
            t.schedule(deadline: .now(), repeating: max(0.25, interval), leeway: .milliseconds(50))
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

    /// 暂停状态下手动刷新一次（与 Windows 的 F5「立即刷新」相同）。
    public func sampleOnce() {
        queue.async { [weak self] in self?.tick() }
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
        var rawProcesses = processSampler.sample()
        enrich(&rawProcesses)
        let apps = RunningApps.descriptors()
        var records = processEngine.ingest(rawProcesses, timestamp: now) { UserDirectory.shared.name(for: $0) }
        let topSnapshot = top.snapshot()
        TopMerge.apply(topSnapshot.stats, status: topSnapshot.status, to: &records)

        let rawSystem = SystemRawSample(
            cpuTicks: ticks,
            memory: systemSampler.memory(),
            disks: diskSampler.sample(),
            interfaces: networkSampler.sample(),
            gpus: gpuSampler.sample(),
            loadAverage: systemSampler.loadAverage(),
            bootDate: Sysctl.bootDate(),
            battery: PowerSources.battery()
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
            duration: ProcessInfo.processInfo.systemUptime - started
        )
        let handler = self.handler
        Task { @MainActor in handler(result) }
    }

    /// 补充来自其他数据源的逐进程指标：网络字节和包数（nettop）、GPU 时间、阻止睡眠、窗口、沙盒、端口。
    /// 被压缩内存、Mach 端口数等来自 top 的数据在计算速率之后合并（见 `TopMerge`）。
    private func enrich(_ samples: inout [RawProcessSample]) {
        let uidByPID = Dictionary(samples.map { ($0.identity.pid, $0.uid) }, uniquingKeysWith: { a, _ in a })
        let net = nettop.snapshot()
        let netSeesOthers = net.reportedPIDs.contains { uidByPID[$0].map { $0 != ownUID } ?? false }
        let gpu = GPUClientSampler.sample()
        let assertions = PowerAssertions.byProcess()
        let windows = WindowOwners.pids()
        var sandboxBudget = 40
        let now = ProcessInfo.processInfo.systemUptime
        let rescanPorts = now - lastPortScan >= 1.9
        if rescanPorts { lastPortScan = now }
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
            }
            if let assertions {
                x.sleepAssertions = .value(assertions[pid] ?? [])
            } else {
                x.sleepAssertions = .unavailable
            }
            if let windows {
                x.hasWindows = .value(windows.contains(pid))
            }
            x.sandboxed = sandbox.lookup(samples[i].executablePath, budget: &sandboxBudget)

            let identity = samples[i].identity
            let cached = portCache[identity]
            let ports: Measured<ProcessPorts>
            if let cached, !rescanPorts || cached.status == .denied {
                ports = cached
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
