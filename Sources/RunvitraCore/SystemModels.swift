import Foundation

// MARK: - 原始数据（平台层填充）

public enum MemoryPressure: String, Sendable, Codable {
    case normal, warning, critical

    public var label: String {
        switch self {
        case .normal: return L("正常")
        case .warning: return L("警告")
        case .critical: return L("严重")
        }
    }
}

/// 整机内存。各项的划分方式与「活动监视器」一致。
public struct MemoryStats: Sendable, Equatable {
    public var totalBytes: UInt64
    public var freeBytes: UInt64
    /// App 内存：匿名页减去可清除页。
    public var appBytes: UInt64
    /// 联动内存（wired），不能被换出或压缩。
    public var wiredBytes: UInt64
    /// 被压缩器占用的物理内存。
    public var compressedBytes: UInt64
    /// 缓存的文件：文件页加可清除页，系统需要时可以回收。
    public var cachedFilesBytes: UInt64
    public var swapTotalBytes: Measured<UInt64>
    public var swapUsedBytes: Measured<UInt64>
    public var pressure: Measured<MemoryPressure>

    public init(
        totalBytes: UInt64,
        freeBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedFilesBytes: UInt64,
        swapTotalBytes: Measured<UInt64>,
        swapUsedBytes: Measured<UInt64>,
        pressure: Measured<MemoryPressure>
    ) {
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.pressure = pressure
    }

    /// 已使用 = App 内存 + 联动内存 + 已压缩。
    public var usedBytes: UInt64 {
        let sum = appBytes &+ wiredBytes &+ compressedBytes
        return min(sum, totalBytes)
    }

    /// 可用 = 总量 - 已使用（包含可回收的文件缓存）。
    public var availableBytes: UInt64 { totalBytes - usedBytes }

    public var usedFraction: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }

    /// 由 VM 页计数构造（页大小在 Apple 芯片上是 16 KB）。
    public static func fromPageCounts(
        totalBytes: UInt64,
        pageSize: UInt64,
        freePages free: UInt64,
        speculativePages speculative: UInt64,
        wiredPages wired: UInt64,
        compressorPages compressor: UInt64,
        purgeablePages purgeable: UInt64,
        externalPages external: UInt64,
        internalPages anonymous: UInt64,
        swapTotal: Measured<UInt64>,
        swapUsed: Measured<UInt64>,
        pressure: Measured<MemoryPressure>
    ) -> MemoryStats {
        let app = anonymous > purgeable ? anonymous - purgeable : 0
        let freePages = free > speculative ? free - speculative : 0
        return MemoryStats(
            totalBytes: totalBytes,
            freeBytes: freePages * pageSize,
            appBytes: app * pageSize,
            wiredBytes: wired * pageSize,
            compressedBytes: compressor * pageSize,
            cachedFilesBytes: (external + purgeable) * pageSize,
            swapTotalBytes: swapTotal,
            swapUsedBytes: swapUsed,
            pressure: pressure
        )
    }
}

public struct DiskDeviceCounters: Sendable, Equatable {
    /// 稳定标识（BSD 名，例如 disk0）。
    public var id: String
    public var name: String
    public var bytesRead: UInt64
    public var bytesWritten: UInt64
    public var operationsRead: UInt64
    public var operationsWritten: UInt64
    /// 累计读取耗时（纳秒）。
    public var readTimeNanos: UInt64
    public var writeTimeNanos: UInt64
    public var isInternal: Bool?

    public init(id: String, name: String, bytesRead: UInt64, bytesWritten: UInt64, operationsRead: UInt64, operationsWritten: UInt64, readTimeNanos: UInt64, writeTimeNanos: UInt64, isInternal: Bool? = nil) {
        self.id = id
        self.name = name
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
        self.operationsRead = operationsRead
        self.operationsWritten = operationsWritten
        self.readTimeNanos = readTimeNanos
        self.writeTimeNanos = writeTimeNanos
        self.isInternal = isInternal
    }
}

public enum NetworkInterfaceKind: String, Sendable, Codable {
    case wifi, ethernet, cellular, bridge, vpn, loopback, other

    public var label: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .ethernet: return L("以太网")
        case .cellular: return L("蜂窝网络")
        case .bridge: return L("网桥")
        case .vpn: return L("VPN / 隧道")
        case .loopback: return L("回环")
        case .other: return L("其他")
        }
    }
}

public struct NetworkInterfaceCounters: Sendable, Equatable {
    public var bsdName: String
    public var displayName: String?
    public var kind: NetworkInterfaceKind
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public var packetsIn: UInt64
    public var packetsOut: UInt64
    public var linkSpeedBitsPerSecond: UInt64?
    public var isUp: Bool
    /// 系统网络设置里登记过的接口（物理网卡、已配置的服务）。用于整机合计，避免把隧道流量重复计算。
    public var isConfigured: Bool
    public var addresses: [String]

    public init(bsdName: String, displayName: String?, kind: NetworkInterfaceKind, bytesIn: UInt64, bytesOut: UInt64, packetsIn: UInt64, packetsOut: UInt64, linkSpeedBitsPerSecond: UInt64?, isUp: Bool, isConfigured: Bool, addresses: [String]) {
        self.bsdName = bsdName
        self.displayName = displayName
        self.kind = kind
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.packetsIn = packetsIn
        self.packetsOut = packetsOut
        self.linkSpeedBitsPerSecond = linkSpeedBitsPerSecond
        self.isUp = isUp
        self.isConfigured = isConfigured
        self.addresses = addresses
    }

    public var title: String { displayName ?? bsdName }
}

/// GPU 数据。利用率来自 IOAccelerator 的 PerformanceStatistics，这是驱动报告的实测值，
/// 但字段名没有公开文档，缺失时为 `.unsupported`。
public struct GPUDeviceSample: Sendable, Equatable {
    public var id: String
    public var name: String
    public var utilization: Measured<Double>
    public var rendererUtilization: Measured<Double>
    public var tilerUtilization: Measured<Double>
    /// 驱动报告的 GPU 正在使用的内存（Apple 芯片为统一内存中的份额）。
    public var memoryInUse: Measured<UInt64>
    /// 独立显卡的显存总量；统一内存架构上为 `.unsupported`。
    public var dedicatedMemoryTotal: Measured<UInt64>
    public var hasUnifiedMemory: Bool?
    public var isLowPower: Bool?
    public var isRemovable: Bool?
    /// Metal 建议的最大工作集，仅供参考，不是显存容量。
    public var recommendedMaxWorkingSet: UInt64?

    public init(id: String, name: String, utilization: Measured<Double>, rendererUtilization: Measured<Double>, tilerUtilization: Measured<Double>, memoryInUse: Measured<UInt64>, dedicatedMemoryTotal: Measured<UInt64>, hasUnifiedMemory: Bool?, isLowPower: Bool?, isRemovable: Bool?, recommendedMaxWorkingSet: UInt64?) {
        self.id = id
        self.name = name
        self.utilization = utilization
        self.rendererUtilization = rendererUtilization
        self.tilerUtilization = tilerUtilization
        self.memoryInUse = memoryInUse
        self.dedicatedMemoryTotal = dedicatedMemoryTotal
        self.hasUnifiedMemory = hasUnifiedMemory
        self.isLowPower = isLowPower
        self.isRemovable = isRemovable
        self.recommendedMaxWorkingSet = recommendedMaxWorkingSet
    }
}

public struct VolumeInfo: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var totalBytes: UInt64
    public var availableBytes: UInt64
    public var isInternal: Bool?
    public var isRoot: Bool

    public init(name: String, path: String, totalBytes: UInt64, availableBytes: UInt64, isInternal: Bool?, isRoot: Bool) {
        self.name = name
        self.path = path
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.isInternal = isInternal
        self.isRoot = isRoot
    }

    public var usedBytes: UInt64 { totalBytes > availableBytes ? totalBytes - availableBytes : 0 }
}

public struct CPUInfo: Sendable, Equatable {
    public var brand: String
    public var physicalCores: Int
    public var logicalCores: Int
    public var performanceCores: Int?
    public var efficiencyCores: Int?
    /// 标称频率。Apple 芯片不公开，取不到时为 `.unsupported`。
    public var nominalFrequencyHz: Measured<UInt64>

    public init(brand: String, physicalCores: Int, logicalCores: Int, performanceCores: Int?, efficiencyCores: Int?, nominalFrequencyHz: Measured<UInt64>) {
        self.brand = brand
        self.physicalCores = physicalCores
        self.logicalCores = logicalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.nominalFrequencyHz = nominalFrequencyHz
    }
}

public struct SystemRawSample: Sendable {
    public var cpuTicks: [CPUTicks]
    public var memory: Measured<MemoryStats>
    public var disks: [DiskDeviceCounters]
    public var interfaces: [NetworkInterfaceCounters]
    public var gpus: [GPUDeviceSample]
    public var loadAverage: [Double]?
    public var bootDate: Date?
    /// 电池；没有电池的 Mac 为 `.unsupported`。
    public var battery: Measured<BatteryStatus>

    public init(cpuTicks: [CPUTicks], memory: Measured<MemoryStats>, disks: [DiskDeviceCounters], interfaces: [NetworkInterfaceCounters], gpus: [GPUDeviceSample], loadAverage: [Double]?, bootDate: Date?, battery: Measured<BatteryStatus> = .unsupported) {
        self.cpuTicks = cpuTicks
        self.memory = memory
        self.disks = disks
        self.interfaces = interfaces
        self.gpus = gpus
        self.loadAverage = loadAverage
        self.bootDate = bootDate
        self.battery = battery
    }
}

// MARK: - 计算结果

public struct DiskMetrics: Sendable, Identifiable, Equatable {
    public var id: String { counters.id }
    public var counters: DiskDeviceCounters
    public var readRate: Measured<Double>
    public var writeRate: Measured<Double>
    public var readOpsRate: Measured<Double>
    public var writeOpsRate: Measured<Double>
    /// 本采样间隔内每次 I/O 的平均耗时（秒）；间隔内没有 I/O 时为 `.value(0)`。
    public var averageLatency: Measured<Double>
}

public struct NetworkInterfaceMetrics: Sendable, Identifiable, Equatable {
    public var id: String { counters.bsdName }
    public var counters: NetworkInterfaceCounters
    /// 接收速率，字节/秒。
    public var receiveRate: Measured<Double>
    /// 发送速率，字节/秒。
    public var sendRate: Measured<Double>
    /// 接收 / 发送包速率，包/秒。
    public var receivePacketRate: Measured<Double>
    public var sendPacketRate: Measured<Double>

    public init(counters: NetworkInterfaceCounters, receiveRate: Measured<Double>, sendRate: Measured<Double>, receivePacketRate: Measured<Double> = .pending, sendPacketRate: Measured<Double> = .pending) {
        self.counters = counters
        self.receiveRate = receiveRate
        self.sendRate = sendRate
        self.receivePacketRate = receivePacketRate
        self.sendPacketRate = sendPacketRate
    }

    /// 计入整机合计的接口：系统网络设置里登记的、非回环、非 VPN 隧道（避免重复计算）。
    public var countsTowardTotal: Bool {
        counters.isConfigured && counters.kind != .loopback && counters.kind != .vpn
    }
}

public struct SystemMetrics: Sendable {
    public var cpu: Measured<CPUUsage>
    public var perCore: [CPUUsage]
    public var memory: Measured<MemoryStats>
    public var disks: [DiskMetrics]
    public var interfaces: [NetworkInterfaceMetrics]
    public var gpus: [GPUDeviceSample]
    public var loadAverage: [Double]?
    public var bootDate: Date?
    public var battery: Measured<BatteryStatus> = .unsupported

    public init(cpu: Measured<CPUUsage>, perCore: [CPUUsage], memory: Measured<MemoryStats>, disks: [DiskMetrics], interfaces: [NetworkInterfaceMetrics], gpus: [GPUDeviceSample], loadAverage: [Double]?, bootDate: Date?, battery: Measured<BatteryStatus> = .unsupported) {
        self.battery = battery
        self.cpu = cpu
        self.perCore = perCore
        self.memory = memory
        self.disks = disks
        self.interfaces = interfaces
        self.gpus = gpus
        self.loadAverage = loadAverage
        self.bootDate = bootDate
    }

    public static let empty = SystemMetrics(cpu: .pending, perCore: [], memory: .pending, disks: [], interfaces: [], gpus: [], loadAverage: nil, bootDate: nil)

    /// 所有磁盘的读取速率合计。
    public var totalDiskReadRate: Measured<Double> { MeasuredSum.sum(disks.map(\.readRate)).total }
    public var totalDiskWriteRate: Measured<Double> { MeasuredSum.sum(disks.map(\.writeRate)).total }

    /// 网络合计只统计系统网络设置里登记的接口，避免隧道（VPN）与物理网卡重复计算。
    public var totalReceiveRate: Measured<Double> {
        let list = interfaces.filter(\.countsTowardTotal)
        return list.isEmpty ? .pending : MeasuredSum.sum(list.map(\.receiveRate)).total
    }

    public var totalSendRate: Measured<Double> {
        let list = interfaces.filter(\.countsTowardTotal)
        return list.isEmpty ? .pending : MeasuredSum.sum(list.map(\.sendRate)).total
    }

    public var totalReceivePacketRate: Measured<Double> {
        let list = interfaces.filter(\.countsTowardTotal)
        return list.isEmpty ? .pending : MeasuredSum.sum(list.map(\.receivePacketRate)).total
    }

    public var totalSendPacketRate: Measured<Double> {
        let list = interfaces.filter(\.countsTowardTotal)
        return list.isEmpty ? .pending : MeasuredSum.sum(list.map(\.sendPacketRate)).total
    }

    /// 接口计数器的累计值（自接口启动以来）。
    public var networkTotals: (bytesIn: UInt64, bytesOut: UInt64, packetsIn: UInt64, packetsOut: UInt64) {
        interfaces.filter(\.countsTowardTotal).reduce((0, 0, 0, 0)) { acc, i in
            (acc.0 &+ i.counters.bytesIn, acc.1 &+ i.counters.bytesOut, acc.2 &+ i.counters.packetsIn, acc.3 &+ i.counters.packetsOut)
        }
    }

    /// 磁盘累计值（自开机或设备连接以来）。
    public var diskTotals: (bytesRead: UInt64, bytesWritten: UInt64, readOps: UInt64, writeOps: UInt64) {
        disks.reduce((0, 0, 0, 0)) { acc, d in
            (acc.0 &+ d.counters.bytesRead, acc.1 &+ d.counters.bytesWritten, acc.2 &+ d.counters.operationsRead, acc.3 &+ d.counters.operationsWritten)
        }
    }

    public var totalDiskReadOpsRate: Measured<Double> { MeasuredSum.sum(disks.map(\.readOpsRate)).total }
    public var totalDiskWriteOpsRate: Measured<Double> { MeasuredSum.sum(disks.map(\.writeOpsRate)).total }
}

/// 把逐次的整机原始采样转换成速率和使用率。
public struct SystemMetricsEngine {
    private var previousTicks: [CPUTicks]?
    private var previousDisks: [String: DiskDeviceCounters] = [:]
    private var previousInterfaces: [String: NetworkInterfaceCounters] = [:]
    private var previousTimestamp: TimeInterval?

    public init() {}

    public mutating func ingest(_ raw: SystemRawSample, timestamp: TimeInterval) -> SystemMetrics {
        let interval = previousTimestamp.map { timestamp - $0 } ?? 0

        var cpu: Measured<CPUUsage> = .pending
        var perCore: [CPUUsage] = []
        if raw.cpuTicks.isEmpty {
            cpu = .unavailable
        } else if let prev = previousTicks, let usage = CPUUsageCalculator.usage(previous: prev, current: raw.cpuTicks) {
            cpu = .value(usage.overall)
            perCore = usage.perCore
        }
        previousTicks = raw.cpuTicks.isEmpty ? nil : raw.cpuTicks

        var disks: [DiskMetrics] = []
        for d in raw.disks {
            let prev = previousDisks[d.id]
            func r(_ a: UInt64?, _ b: UInt64) -> Measured<Double> {
                guard let a, let v = CounterDelta.rate(previous: a, current: b, interval: interval) else { return .pending }
                return .value(v)
            }
            var latency: Measured<Double> = .pending
            if let prev,
               let ops = CounterDelta.delta(previous: prev.operationsRead &+ prev.operationsWritten, current: d.operationsRead &+ d.operationsWritten),
               let t = CounterDelta.delta(previous: prev.readTimeNanos &+ prev.writeTimeNanos, current: d.readTimeNanos &+ d.writeTimeNanos),
               interval > 0 {
                latency = .value(ops > 0 ? Double(t) / Double(ops) / 1_000_000_000 : 0)
            }
            disks.append(DiskMetrics(
                counters: d,
                readRate: r(prev?.bytesRead, d.bytesRead),
                writeRate: r(prev?.bytesWritten, d.bytesWritten),
                readOpsRate: r(prev?.operationsRead, d.operationsRead),
                writeOpsRate: r(prev?.operationsWritten, d.operationsWritten),
                averageLatency: latency
            ))
        }
        previousDisks = Dictionary(raw.disks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var interfaces: [NetworkInterfaceMetrics] = []
        for i in raw.interfaces {
            let prev = previousInterfaces[i.bsdName]
            func r(_ a: UInt64?, _ b: UInt64) -> Measured<Double> {
                guard let a, let v = CounterDelta.rate(previous: a, current: b, interval: interval) else { return .pending }
                return .value(v)
            }
            interfaces.append(NetworkInterfaceMetrics(
                counters: i,
                receiveRate: r(prev?.bytesIn, i.bytesIn),
                sendRate: r(prev?.bytesOut, i.bytesOut),
                receivePacketRate: r(prev?.packetsIn, i.packetsIn),
                sendPacketRate: r(prev?.packetsOut, i.packetsOut)
            ))
        }
        previousInterfaces = Dictionary(raw.interfaces.map { ($0.bsdName, $0) }, uniquingKeysWith: { a, _ in a })

        previousTimestamp = timestamp
        return SystemMetrics(
            cpu: cpu,
            perCore: perCore,
            memory: raw.memory,
            disks: disks,
            interfaces: interfaces,
            gpus: raw.gpus,
            loadAverage: raw.loadAverage,
            bootDate: raw.bootDate,
            battery: raw.battery
        )
    }

    public mutating func reset() {
        previousTicks = nil
        previousDisks = [:]
        previousInterfaces = [:]
        previousTimestamp = nil
    }
}
