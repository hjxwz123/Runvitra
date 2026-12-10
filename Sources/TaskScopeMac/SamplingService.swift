import Foundation
import TaskScopeCore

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

    private let queue = DispatchQueue(label: "TaskScope.sampling", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let handler: Handler

    // 以下只在 queue 上访问。
    private var processSampler: ProcessSampler?
    private var systemSampler: SystemSampler?
    private var diskSampler: DiskSampler?
    private var networkSampler: NetworkSampler?
    private var gpuSampler: GPUSampler?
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
        let rawProcesses = processSampler.sample()
        let apps = RunningApps.descriptors()
        let records = processEngine.ingest(rawProcesses, timestamp: now) { UserDirectory.shared.name(for: $0) }

        let rawSystem = SystemRawSample(
            cpuTicks: ticks,
            memory: systemSampler.memory(),
            disks: diskSampler.sample(),
            interfaces: networkSampler.sample(),
            gpus: gpuSampler.sample(),
            loadAverage: systemSampler.loadAverage(),
            bootDate: Sysctl.bootDate()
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
}
