import Foundation

/// 进程身份：PID 加启动时间。
///
/// PID 会被复用，单靠 PID 不能确认「还是那个进程」。启动时间精确到微秒，
/// 两者合在一起，在结束进程、调整优先级前用来核对目标没有变化。
public struct ProcessIdentity: Hashable, Sendable, Codable, CustomStringConvertible {
    public let pid: Int32
    /// 进程启动时间，自 1970-01-01 起的微秒数。
    public let startMicroseconds: UInt64

    public init(pid: Int32, startMicroseconds: UInt64) {
        self.pid = pid
        self.startMicroseconds = startMicroseconds
    }

    public var startDate: Date {
        Date(timeIntervalSince1970: TimeInterval(startMicroseconds) / 1_000_000)
    }

    public var description: String { "PID \(pid) @ \(startMicroseconds)" }
}

public enum ProcessRunState: String, Sendable, Codable {
    case running
    case sleeping
    case stopped
    case zombie
    case idle
    case unknown

    public var label: String {
        switch self {
        case .running: return L("运行中")
        case .sleeping: return L("运行中")
        case .stopped: return L("已暂停")
        case .zombie: return L("僵尸")
        case .idle: return L("正在创建")
        case .unknown: return L("未知")
        }
    }
}

public enum ProcessArchitecture: String, Sendable, Codable {
    case appleSilicon
    case intel
    case intelTranslated
    case unknown

    public var label: String {
        switch self {
        case .appleSilicon: return "Apple"
        case .intel: return "Intel"
        case .intelTranslated: return L("Intel（Rosetta）")
        case .unknown: return "—"
        }
    }
}

/// 平台层一次采样得到的单个进程原始数据（累计计数器，未做差值）。
public struct RawProcessSample: Sendable {
    public var identity: ProcessIdentity
    public var parentPID: Int32
    public var uid: UInt32
    public var name: String
    public var executablePath: String?
    public var architecture: ProcessArchitecture
    public var runState: ProcessRunState
    public var nice: Int32?
    /// 累计 CPU 时间（用户态 + 内核态），纳秒。
    public var cpuTimeNanos: Measured<UInt64>
    /// 物理内存占用（phys_footprint，与「活动监视器」的「内存」列同源）。
    public var memoryFootprint: Measured<UInt64>
    /// 常驻内存（RSS）。
    public var residentMemory: Measured<UInt64>
    /// 累计磁盘读取字节数。
    public var diskReadBytes: Measured<UInt64>
    /// 累计磁盘写入字节数。
    public var diskWrittenBytes: Measured<UInt64>
    public var threadCount: Measured<Int>
    /// 活动监视器风格的扩展指标。
    public var extras: RawProcessExtras

    public init(
        identity: ProcessIdentity,
        parentPID: Int32,
        uid: UInt32,
        name: String,
        executablePath: String?,
        architecture: ProcessArchitecture = .unknown,
        runState: ProcessRunState = .unknown,
        nice: Int32? = nil,
        cpuTimeNanos: Measured<UInt64>,
        memoryFootprint: Measured<UInt64>,
        residentMemory: Measured<UInt64>,
        diskReadBytes: Measured<UInt64>,
        diskWrittenBytes: Measured<UInt64>,
        threadCount: Measured<Int>,
        extras: RawProcessExtras = RawProcessExtras()
    ) {
        self.identity = identity
        self.parentPID = parentPID
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.architecture = architecture
        self.runState = runState
        self.nice = nice
        self.cpuTimeNanos = cpuTimeNanos
        self.memoryFootprint = memoryFootprint
        self.residentMemory = residentMemory
        self.diskReadBytes = diskReadBytes
        self.diskWrittenBytes = diskWrittenBytes
        self.threadCount = threadCount
        self.extras = extras
    }
}

/// 从系统 top 工具补上的核心指标。
public struct TopFilledFields: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let cpu = TopFilledFields(rawValue: 1 << 0)
    public static let cpuTime = TopFilledFields(rawValue: 1 << 1)
    public static let memory = TopFilledFields(rawValue: 1 << 2)
    public static let threads = TopFilledFields(rawValue: 1 << 3)
}

/// 计算后的单个进程数据，界面、历史、提醒、导出都使用它。
public struct ProcessRecord: Identifiable, Sendable {
    public var id: ProcessIdentity { identity }
    public var identity: ProcessIdentity
    public var parentPID: Int32
    public var uid: UInt32
    public var userName: String
    public var name: String
    public var executablePath: String?
    public var architecture: ProcessArchitecture
    public var runState: ProcessRunState
    public var nice: Int32?

    /// CPU 使用率，以「单个逻辑核心 = 100%」为单位（与活动监视器一致，可超过 100%）。
    /// 界面按设置换算成「全部核心 = 100%」的 Windows 风格。
    public var cpuCorePercent: Measured<Double>
    public var cpuTimeTotal: Measured<TimeInterval>
    public var memoryFootprint: Measured<UInt64>
    public var residentMemory: Measured<UInt64>
    public var diskReadRate: Measured<Double>
    public var diskWriteRate: Measured<Double>
    public var diskReadTotal: Measured<UInt64>
    public var diskWriteTotal: Measured<UInt64>
    public var threadCount: Measured<Int>
    /// 活动监视器风格的扩展指标。
    public var activity: ProcessActivity
    /// 逐进程网络收发合计速率（来自系统 nettop 工具；不可用时为「不支持」）。
    public var networkRate: Measured<Double> { activity.networkTotalRate }
    /// 逐进程 GPU 使用率（GPU 驱动报告的 GPU 时间；不可用时为「不支持」）。
    public var gpuPercent: Measured<Double> { activity.gpuPercent }

    /// 与上一次采样之间的增量，供应用历史记录累加。
    public var cpuDeltaNanos: UInt64?
    public var diskReadDelta: UInt64?
    public var diskWriteDelta: UInt64?
    public var networkDelta: UInt64?
    public var energyDeltaNanojoules: UInt64?
    /// CPU、内存、线程等核心指标里，有哪些是从系统 top 工具补上的（libproc 对其他用户的进程无权限时）。
    public var topFilledFields: TopFilledFields = []

    public var pid: Int32 { identity.pid }
    public var startDate: Date { identity.startDate }

    public init(
        identity: ProcessIdentity,
        parentPID: Int32,
        uid: UInt32,
        userName: String,
        name: String,
        executablePath: String?,
        architecture: ProcessArchitecture,
        runState: ProcessRunState,
        nice: Int32?,
        cpuCorePercent: Measured<Double>,
        cpuTimeTotal: Measured<TimeInterval>,
        memoryFootprint: Measured<UInt64>,
        residentMemory: Measured<UInt64>,
        diskReadRate: Measured<Double>,
        diskWriteRate: Measured<Double>,
        diskReadTotal: Measured<UInt64>,
        diskWriteTotal: Measured<UInt64>,
        threadCount: Measured<Int>,
        activity: ProcessActivity = .unsupported,
        cpuDeltaNanos: UInt64? = nil,
        diskReadDelta: UInt64? = nil,
        diskWriteDelta: UInt64? = nil,
        networkDelta: UInt64? = nil,
        energyDeltaNanojoules: UInt64? = nil
    ) {
        self.identity = identity
        self.parentPID = parentPID
        self.uid = uid
        self.userName = userName
        self.name = name
        self.executablePath = executablePath
        self.architecture = architecture
        self.runState = runState
        self.nice = nice
        self.cpuCorePercent = cpuCorePercent
        self.cpuTimeTotal = cpuTimeTotal
        self.memoryFootprint = memoryFootprint
        self.residentMemory = residentMemory
        self.diskReadRate = diskReadRate
        self.diskWriteRate = diskWriteRate
        self.diskReadTotal = diskReadTotal
        self.diskWriteTotal = diskWriteTotal
        self.threadCount = threadCount
        self.activity = activity
        self.cpuDeltaNanos = cpuDeltaNanos
        self.diskReadDelta = diskReadDelta
        self.diskWriteDelta = diskWriteDelta
        self.networkDelta = networkDelta
        self.energyDeltaNanojoules = energyDeltaNanojoules
    }

    /// 是否有任一核心指标因权限不足而读不到。
    public var hasDeniedMetrics: Bool {
        cpuCorePercent.status == .denied || memoryFootprint.status == .denied
    }
}

/// CPU 百分比的显示方式。
public enum CPUPercentMode: String, Sendable, Codable, CaseIterable {
    /// 全部逻辑核心合计为 100%（Windows 任务管理器的方式）。
    case totalCapacity
    /// 单个逻辑核心为 100%，多线程进程可以超过 100%（活动监视器的方式）。
    case perCore

    public var label: String {
        switch self {
        case .totalCapacity: return L("全部核心合计 100%")
        case .perCore: return L("每个核心 100%")
        }
    }

    public func convert(corePercent: Double, logicalCores: Int) -> Double {
        switch self {
        case .totalCapacity:
            return corePercent / Double(max(1, logicalCores))
        case .perCore:
            return corePercent
        }
    }
}
