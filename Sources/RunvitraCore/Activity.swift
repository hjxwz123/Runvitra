import Foundation
import CoreFoundation

// 活动监视器（Activity Monitor）风格的扩展指标、视图筛选、进程层级、信号。

// MARK: - 原始扩展指标

/// 平台层采到的扩展指标（累计值，未做差值）。默认全部为「不支持」，平台层能读到哪个就填哪个。
public struct RawProcessExtras: Sendable {
    /// 进程组 ID（所有进程可读）。
    public var processGroupID: Int32?
    /// 累计空闲唤醒次数（ri_pkg_idle_wkups）。
    public var idleWakeups: Measured<UInt64>
    /// 累计中断唤醒次数（ri_interrupt_wkups）。
    public var interruptWakeups: Measured<UInt64>
    /// 内核统计的累计能耗，纳焦（ri_energy_nj，仅 Apple 芯片）。
    public var energyNanojoules: Measured<UInt64>
    /// 生命周期内的最大内存占用（ri_lifetime_max_phys_footprint）。
    public var peakFootprint: Measured<UInt64>
    /// 虚拟内存大小（pti_virtual_size）。
    public var virtualSize: Measured<UInt64>
    /// 正在运行的线程数（pti_numrunning）。
    public var runningThreads: Measured<Int>
    /// 上下文切换次数（pti_csw）。
    public var contextSwitches: Measured<UInt64>
    /// 缺页次数（pti_faults）。
    public var faults: Measured<UInt64>
    /// 页面调入次数（pti_pageins）。
    public var pageins: Measured<UInt64>
    public var machMessagesSent: Measured<UInt64>
    public var machMessagesReceived: Measured<UInt64>
    public var machSyscalls: Measured<UInt64>
    public var unixSyscalls: Measured<UInt64>
    /// 自 Runvitra 开始监测以来该进程接收 / 发送的网络字节数（系统 nettop 工具报告）。
    public var networkBytesIn: Measured<UInt64>
    public var networkBytesOut: Measured<UInt64>
    /// 自 Runvitra 开始监测以来该进程接收 / 发送的网络包数（nettop）。
    public var networkPacketsIn: Measured<UInt64>
    public var networkPacketsOut: Measured<UInt64>
    /// GPU 驱动报告的累计 GPU 时间，纳秒。
    public var gpuTimeNanos: Measured<UInt64>
    /// 该进程持有的阻止睡眠的电源断言名称；空数组表示没有。
    public var sleepAssertions: Measured<[String]>
    /// 是否有屏幕上的窗口。
    public var hasWindows: Measured<Bool>
    /// 可执行文件是否带 App Sandbox 权利（来自代码签名）。
    public var sandboxed: Measured<Bool>
    /// 正在监听的端口和已建立的 TCP 连接数（libproc，只能读自己的进程）。
    public var ports: Measured<ProcessPorts>
    /// 网络计数（nettop）和 GPU 时间实际读取的时刻（单调时钟秒）。这些来源不是每轮都读：
    /// 速率按两次读取之间的真实间隔计算，没有新读数的轮次沿用上一次的速率。nil 表示每轮都读。
    public var networkSampleTime: TimeInterval?
    public var gpuSampleTime: TimeInterval?

    public init(
        processGroupID: Int32? = nil,
        idleWakeups: Measured<UInt64> = .unsupported,
        interruptWakeups: Measured<UInt64> = .unsupported,
        energyNanojoules: Measured<UInt64> = .unsupported,
        peakFootprint: Measured<UInt64> = .unsupported,
        virtualSize: Measured<UInt64> = .unsupported,
        runningThreads: Measured<Int> = .unsupported,
        contextSwitches: Measured<UInt64> = .unsupported,
        faults: Measured<UInt64> = .unsupported,
        pageins: Measured<UInt64> = .unsupported,
        machMessagesSent: Measured<UInt64> = .unsupported,
        machMessagesReceived: Measured<UInt64> = .unsupported,
        machSyscalls: Measured<UInt64> = .unsupported,
        unixSyscalls: Measured<UInt64> = .unsupported,
        networkBytesIn: Measured<UInt64> = .unsupported,
        networkBytesOut: Measured<UInt64> = .unsupported,
        networkPacketsIn: Measured<UInt64> = .unsupported,
        networkPacketsOut: Measured<UInt64> = .unsupported,
        gpuTimeNanos: Measured<UInt64> = .unsupported,
        sleepAssertions: Measured<[String]> = .unsupported,
        hasWindows: Measured<Bool> = .unsupported,
        sandboxed: Measured<Bool> = .unsupported,
        ports: Measured<ProcessPorts> = .unsupported
    ) {
        self.processGroupID = processGroupID
        self.idleWakeups = idleWakeups
        self.interruptWakeups = interruptWakeups
        self.energyNanojoules = energyNanojoules
        self.peakFootprint = peakFootprint
        self.virtualSize = virtualSize
        self.runningThreads = runningThreads
        self.contextSwitches = contextSwitches
        self.faults = faults
        self.pageins = pageins
        self.machMessagesSent = machMessagesSent
        self.machMessagesReceived = machMessagesReceived
        self.machSyscalls = machSyscalls
        self.unixSyscalls = unixSyscalls
        self.networkBytesIn = networkBytesIn
        self.networkBytesOut = networkBytesOut
        self.networkPacketsIn = networkPacketsIn
        self.networkPacketsOut = networkPacketsOut
        self.gpuTimeNanos = gpuTimeNanos
        self.sleepAssertions = sleepAssertions
        self.hasWindows = hasWindows
        self.sandboxed = sandboxed
        self.ports = ports
    }

    /// 读取失败时，把所有「每进程计数器」统一标成同一个状态（例如权限不足）。
    public mutating func markCounters(_ status: MeasurementStatus) {
        idleWakeups = .withoutValue(status)
        interruptWakeups = .withoutValue(status)
        energyNanojoules = .withoutValue(status)
        peakFootprint = .withoutValue(status)
    }

    public mutating func markTaskInfo(_ status: MeasurementStatus) {
        virtualSize = .withoutValue(status)
        runningThreads = .withoutValue(status)
        contextSwitches = .withoutValue(status)
        faults = .withoutValue(status)
        pageins = .withoutValue(status)
        machMessagesSent = .withoutValue(status)
        machMessagesReceived = .withoutValue(status)
        machSyscalls = .withoutValue(status)
        unixSyscalls = .withoutValue(status)
    }
}

// MARK: - 计算后的扩展指标

/// 计算后的扩展指标（速率、累计值）。
public struct ProcessActivity: Sendable {
    public var processGroupID: Int32?
    /// 每秒空闲唤醒次数。
    public var idleWakeupsRate: Measured<Double>
    public var idleWakeupsTotal: Measured<UInt64>
    public var interruptWakeupsTotal: Measured<UInt64>
    /// 平均 CPU 功耗（毫瓦），由内核统计的能耗差值除以间隔得到。
    public var cpuPowerMilliwatts: Measured<Double>
    /// 进程启动以来内核统计的能耗，焦耳。
    public var energyTotalJoules: Measured<Double>
    public var peakFootprint: Measured<UInt64>
    public var virtualSize: Measured<UInt64>
    public var runningThreads: Measured<Int>
    public var contextSwitches: Measured<UInt64>
    public var faults: Measured<UInt64>
    public var pageins: Measured<UInt64>
    public var machMessagesSent: Measured<UInt64>
    public var machMessagesReceived: Measured<UInt64>
    public var machSyscalls: Measured<UInt64>
    public var unixSyscalls: Measured<UInt64>
    /// 网络接收 / 发送速率，字节/秒。
    public var networkReceiveRate: Measured<Double>
    public var networkSendRate: Measured<Double>
    /// 自 Runvitra 开始监测以来的接收 / 发送字节数。
    public var networkReceivedTotal: Measured<UInt64>
    public var networkSentTotal: Measured<UInt64>
    /// 网络收 / 发包速率（包/秒）与自开始监测以来的包数。
    public var networkPacketsInRate: Measured<Double>
    public var networkPacketsOutRate: Measured<Double>
    public var networkPacketsInTotal: Measured<UInt64>
    public var networkPacketsOutTotal: Measured<UInt64>
    /// 被压缩的内存（系统 top 工具报告的 CMPRS）。
    public var compressedMemory: Measured<UInt64>
    /// Mach 端口数（系统 top 工具报告的 #PORTS）。
    public var machPorts: Measured<Int>
    /// top 报告的 POWER 能耗分数（相对值，没有单位）。
    public var powerScore: Measured<Double>
    /// 可清除的内存（系统 top 工具报告的 PURG）。
    public var purgeableMemory: Measured<UInt64>
    /// GPU 使用率（100% = 一块 GPU 的全部时间）。
    public var gpuPercent: Measured<Double>
    public var gpuTimeTotal: Measured<TimeInterval>
    public var sleepAssertions: Measured<[String]>
    public var hasWindows: Measured<Bool>
    public var sandboxed: Measured<Bool>
    /// 正在监听的端口和已建立的 TCP 连接数。
    public var ports: Measured<ProcessPorts>

    public init(
        processGroupID: Int32? = nil,
        idleWakeupsRate: Measured<Double> = .unsupported,
        idleWakeupsTotal: Measured<UInt64> = .unsupported,
        interruptWakeupsTotal: Measured<UInt64> = .unsupported,
        cpuPowerMilliwatts: Measured<Double> = .unsupported,
        energyTotalJoules: Measured<Double> = .unsupported,
        peakFootprint: Measured<UInt64> = .unsupported,
        virtualSize: Measured<UInt64> = .unsupported,
        runningThreads: Measured<Int> = .unsupported,
        contextSwitches: Measured<UInt64> = .unsupported,
        faults: Measured<UInt64> = .unsupported,
        pageins: Measured<UInt64> = .unsupported,
        machMessagesSent: Measured<UInt64> = .unsupported,
        machMessagesReceived: Measured<UInt64> = .unsupported,
        machSyscalls: Measured<UInt64> = .unsupported,
        unixSyscalls: Measured<UInt64> = .unsupported,
        networkReceiveRate: Measured<Double> = .unsupported,
        networkSendRate: Measured<Double> = .unsupported,
        networkReceivedTotal: Measured<UInt64> = .unsupported,
        networkSentTotal: Measured<UInt64> = .unsupported,
        networkPacketsInRate: Measured<Double> = .unsupported,
        networkPacketsOutRate: Measured<Double> = .unsupported,
        networkPacketsInTotal: Measured<UInt64> = .unsupported,
        networkPacketsOutTotal: Measured<UInt64> = .unsupported,
        compressedMemory: Measured<UInt64> = .unsupported,
        machPorts: Measured<Int> = .unsupported,
        powerScore: Measured<Double> = .unsupported,
        purgeableMemory: Measured<UInt64> = .unsupported,
        gpuPercent: Measured<Double> = .unsupported,
        gpuTimeTotal: Measured<TimeInterval> = .unsupported,
        sleepAssertions: Measured<[String]> = .unsupported,
        hasWindows: Measured<Bool> = .unsupported,
        sandboxed: Measured<Bool> = .unsupported,
        ports: Measured<ProcessPorts> = .unsupported
    ) {
        self.processGroupID = processGroupID
        self.idleWakeupsRate = idleWakeupsRate
        self.idleWakeupsTotal = idleWakeupsTotal
        self.interruptWakeupsTotal = interruptWakeupsTotal
        self.cpuPowerMilliwatts = cpuPowerMilliwatts
        self.energyTotalJoules = energyTotalJoules
        self.peakFootprint = peakFootprint
        self.virtualSize = virtualSize
        self.runningThreads = runningThreads
        self.contextSwitches = contextSwitches
        self.faults = faults
        self.pageins = pageins
        self.machMessagesSent = machMessagesSent
        self.machMessagesReceived = machMessagesReceived
        self.machSyscalls = machSyscalls
        self.unixSyscalls = unixSyscalls
        self.networkReceiveRate = networkReceiveRate
        self.networkSendRate = networkSendRate
        self.networkReceivedTotal = networkReceivedTotal
        self.networkSentTotal = networkSentTotal
        self.networkPacketsInRate = networkPacketsInRate
        self.networkPacketsOutRate = networkPacketsOutRate
        self.networkPacketsInTotal = networkPacketsInTotal
        self.networkPacketsOutTotal = networkPacketsOutTotal
        self.compressedMemory = compressedMemory
        self.machPorts = machPorts
        self.powerScore = powerScore
        self.purgeableMemory = purgeableMemory
        self.gpuPercent = gpuPercent
        self.gpuTimeTotal = gpuTimeTotal
        self.sleepAssertions = sleepAssertions
        self.hasWindows = hasWindows
        self.sandboxed = sandboxed
        self.ports = ports
    }

    public static let unsupported = ProcessActivity()

    /// 是否阻止系统睡眠。
    public var preventsSleep: Measured<Bool> { sleepAssertions.map { !$0.isEmpty } }

    /// 网络收发合计速率。
    public var networkTotalRate: Measured<Double> {
        MeasuredSum.sum([networkReceiveRate, networkSendRate]).total
    }
}

// MARK: - 视图筛选（活动监视器「显示」菜单）

public enum ProcessViewFilter: String, Sendable, Codable, CaseIterable, Identifiable {
    case all
    case hierarchical
    case mine
    case system
    case otherUsers
    case active
    case inactive
    case windowed
    case gpu
    case selected
    case recentApps

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L("所有进程")
        case .hierarchical: return L("所有进程（分层）")
        case .mine: return L("我的进程")
        case .system: return L("系统进程")
        case .otherUsers: return L("其他用户的进程")
        case .active: return L("活跃进程")
        case .inactive: return L("不活跃进程")
        case .windowed: return L("有窗口的进程")
        case .gpu: return L("使用 GPU 的进程")
        case .selected: return L("所选进程")
        case .recentApps: return L("过去 12 小时内的应用")
        }
    }

    public var explanation: String {
        switch self {
        case .all: return L("全部进程，平铺显示。")
        case .hierarchical: return L("按父子关系分层显示全部进程。")
        case .mine: return L("当前用户拥有的进程。")
        case .system: return L("root 和系统账号（uid < 500、以 _ 开头）拥有的进程。")
        case .otherUsers: return L("其他普通用户拥有的进程。")
        case .active: return L("上一个采样间隔内使用了 CPU 的进程。读不到 CPU 的进程（权限不足）不计入。")
        case .inactive: return L("上一个采样间隔内没有使用 CPU 的进程。读不到 CPU 的进程不计入。")
        case .windowed: return L("在屏幕上有窗口的进程。")
        case .gpu: return L("GPU 驱动报告有 GPU 时间的进程。")
        case .selected: return L("选择此视图时选中的进程。")
        case .recentApps: return L("正在运行的应用，以及 Runvitra 在过去 12 小时内记录到、现已退出的应用。只包括 Runvitra 记录期间见到的应用。")
        }
    }

    /// 判断记录是否通过筛选。`selected` 为选择该视图时冻结的选中集合。
    /// - Parameter appPIDs: 正在运行的普通应用（有程序坞图标）的 PID，用于「过去 12 小时内的应用」。
    public func includes(_ r: ProcessRecord, currentUID: UInt32, selected: Set<ProcessIdentity>, appPIDs: Set<Int32> = []) -> Bool {
        switch self {
        case .recentApps:
            return appPIDs.contains(r.pid)
        case .all, .hierarchical:
            return true
        case .mine:
            return r.uid == currentUID
        case .system:
            return UserAggregator.isSystemAccount(uid: r.uid, name: r.userName)
        case .otherUsers:
            return r.uid != currentUID && !UserAggregator.isSystemAccount(uid: r.uid, name: r.userName)
        case .active:
            guard let cpu = r.cpuCorePercent.value else { return false }
            return cpu >= 0.05
        case .inactive:
            guard let cpu = r.cpuCorePercent.value else { return false }
            return cpu < 0.05
        case .windowed:
            return r.activity.hasWindows.value == true
        case .gpu:
            if let t = r.activity.gpuTimeTotal.value, t > 0 { return true }
            if let p = r.activity.gpuPercent.value, p > 0 { return true }
            return false
        case .selected:
            return selected.contains(r.identity)
        }
    }

    /// 读不到判断依据的进程数（例如活跃 / 不活跃视图中 CPU 无权限的进程）。
    public func undecidableCount(_ records: [ProcessRecord]) -> Int {
        switch self {
        case .active, .inactive:
            return records.filter { !$0.cpuCorePercent.isMeasured }.count
        case .windowed:
            return records.filter { !$0.activity.hasWindows.isMeasured }.count
        case .gpu:
            return records.filter { !$0.activity.gpuTimeTotal.isMeasured && !$0.activity.gpuPercent.isMeasured }.count
        default:
            return 0
        }
    }
}

// MARK: - 进程层级

public struct ProcessTreeNode: Sendable, Identifiable {
    public var id: ProcessIdentity { record.identity }
    public var record: ProcessRecord
    public var children: [ProcessTreeNode]
    /// 本身不符合搜索 / 筛选条件，只为了显示路径而保留的祖先节点。
    public var isContextOnly: Bool

    public init(record: ProcessRecord, children: [ProcessTreeNode], isContextOnly: Bool = false) {
        self.record = record
        self.children = children
        self.isContextOnly = isContextOnly
    }

    /// 子树中的节点总数（含自身）。
    public var count: Int { 1 + children.reduce(0) { $0 + $1.count } }
}

public enum ProcessTree {
    /// 按父进程 PID 建树。父进程不存在、或父进程的启动时间晚于子进程（PID 已被复用）时，
    /// 子进程作为根节点。`include` 为 false 的节点只在它有符合条件的后代时作为上下文保留。
    public static func build(
        _ records: [ProcessRecord],
        sort: ProcessSort,
        include: (ProcessRecord) -> Bool = { _ in true }
    ) -> [ProcessTreeNode] {
        let byPID = Dictionary(records.map { ($0.pid, $0) }, uniquingKeysWith: { a, b in a.identity.startMicroseconds >= b.identity.startMicroseconds ? a : b })
        var childrenOf: [Int32: [ProcessRecord]] = [:]
        var roots: [ProcessRecord] = []
        for r in byPID.values {
            if r.parentPID != r.pid, let parent = byPID[r.parentPID],
               parent.identity.startMicroseconds <= r.identity.startMicroseconds {
                childrenOf[parent.pid, default: []].append(r)
            } else {
                roots.append(r)
            }
        }

        func make(_ r: ProcessRecord, depth: Int) -> ProcessTreeNode? {
            // 防御：异常数据形成很深的链时停止。
            guard depth < 512 else { return nil }
            let kids = (childrenOf[r.pid] ?? [])
                .sorted(by: sort.areInIncreasingOrder)
                .compactMap { make($0, depth: depth + 1) }
            let matches = include(r)
            if !matches && kids.isEmpty { return nil }
            return ProcessTreeNode(record: r, children: kids, isContextOnly: !matches)
        }

        return roots.sorted(by: sort.areInIncreasingOrder).compactMap { make($0, depth: 0) }
    }

    /// 深度优先展开（用于计数、导出、键盘导航测试）。
    public static func flatten(_ nodes: [ProcessTreeNode]) -> [ProcessTreeNode] {
        var out: [ProcessTreeNode] = []
        func walk(_ n: ProcessTreeNode) {
            out.append(n)
            n.children.forEach(walk)
        }
        nodes.forEach(walk)
        return out
    }
}

// MARK: - 信号

/// 可以发送给进程的信号（活动监视器「向进程发送信号」）。具体数值由平台层映射。
public enum ProcessSignal: String, Sendable, CaseIterable, Identifiable {
    case hangup, interrupt, quit, abort, kill, alarm, terminate, stop, resume, user1, user2

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .hangup: return "SIGHUP"
        case .interrupt: return "SIGINT"
        case .quit: return "SIGQUIT"
        case .abort: return "SIGABRT"
        case .kill: return "SIGKILL"
        case .alarm: return "SIGALRM"
        case .terminate: return "SIGTERM"
        case .stop: return "SIGSTOP"
        case .resume: return "SIGCONT"
        case .user1: return "SIGUSR1"
        case .user2: return "SIGUSR2"
        }
    }

    public var title: String {
        switch self {
        case .hangup: return L("挂起（SIGHUP）")
        case .interrupt: return L("中断（SIGINT）")
        case .quit: return L("退出并转储（SIGQUIT）")
        case .abort: return L("中止（SIGABRT）")
        case .kill: return L("强制结束（SIGKILL）")
        case .alarm: return L("闹钟（SIGALRM）")
        case .terminate: return L("终止（SIGTERM）")
        case .stop: return L("暂停进程（SIGSTOP）")
        case .resume: return L("继续进程（SIGCONT）")
        case .user1: return L("用户自定义 1（SIGUSR1）")
        case .user2: return L("用户自定义 2（SIGUSR2）")
        }
    }

    /// 信号的效果说明，显示在确认对话框里。
    public var effect: String {
        switch self {
        case .hangup: return L("很多守护进程收到后会重新读取配置；普通程序通常会退出。")
        case .interrupt: return L("相当于在终端按 Control-C，程序通常会退出。")
        case .quit: return L("程序通常会退出，并可能生成崩溃报告。")
        case .abort: return L("程序会异常终止并生成崩溃报告。")
        case .kill: return L("立即结束，进程无法拦截，未保存的数据会丢失。")
        case .alarm: return L("大多数程序收到后会退出。")
        case .terminate: return L("请求进程退出，进程可以先清理再退出。")
        case .stop: return L("进程会被冻结，直到收到「继续进程」。冻结的应用会显示为无响应。")
        case .resume: return L("让被暂停的进程继续运行。")
        case .user1, .user2: return L("含义由程序自行定义；没有处理该信号的程序会退出。")
        }
    }

    /// 是否可能导致进程结束或数据丢失（需要确认）。
    public var isDestructive: Bool {
        switch self {
        case .resume: return false
        default: return true
        }
    }

    /// 活动监视器菜单中常用的信号顺序。
    public static let menuOrder: [ProcessSignal] = [.terminate, .hangup, .interrupt, .quit, .abort, .kill, .alarm, .user1, .user2, .stop, .resume]
}

// MARK: - nettop 输出解析

/// 解析系统自带 `nettop -P -L 1 -x` 的 CSV 输出，得到每个进程的累计收发字节。
///
/// 输出格式（逗号分隔，首行为表头）：
/// `time,,interface,state,bytes_in,bytes_out,...`
/// `12:00:00.123456,Safari.1234,,,123,456,...`
/// 第二列为「进程名.PID」。表头可能在每次采样前重复出现。
public enum NettopParser {
    public struct Counters: Sendable, Equatable {
        public var bytesIn: UInt64
        public var bytesOut: UInt64
        /// 旧版输出格式没有包数时为 nil。
        public var packetsIn: UInt64?
        public var packetsOut: UInt64?
        public init(bytesIn: UInt64, bytesOut: UInt64, packetsIn: UInt64? = nil, packetsOut: UInt64? = nil) {
            self.bytesIn = bytesIn
            self.bytesOut = bytesOut
            self.packetsIn = packetsIn
            self.packetsOut = packetsOut
        }
    }

    /// 只输出需要的列：`nettop -P -L 1 -x -n -J bytes_in,bytes_out,packets_in,packets_out`。
    public static let columnArguments = ["-J", "bytes_in,bytes_out,packets_in,packets_out"]

    /// 返回 nil 表示没有找到可识别的表头（格式不符，按「不支持」处理）。
    ///
    /// 进程列是表头里名字为空的那一列：默认格式为 `time,,interface,…`（第 2 列），
    /// 用 -J 指定列时为 `,packets_in,bytes_in,…`（第 1 列）。
    public static func parse(_ text: String) -> [Int32: Counters]? {
        var columns: (process: Int, bytesIn: Int, bytesOut: Int, packetsIn: Int?, packetsOut: Int?)?
        var result: [Int32: Counters] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let fields = rawLine.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 2 else { continue }
            if let i = fields.firstIndex(of: "bytes_in"), let o = fields.firstIndex(of: "bytes_out") {
                guard let process = fields.firstIndex(of: "") else { continue }
                columns = (process, i, o, fields.firstIndex(of: "packets_in"), fields.firstIndex(of: "packets_out"))
                // 新的一次采样：只保留最后一次采样的数据。
                result.removeAll(keepingCapacity: true)
                continue
            }
            guard let c = columns,
                  fields.count > max(c.process, c.bytesIn, c.bytesOut, c.packetsIn ?? 0, c.packetsOut ?? 0),
                  let pid = pid(fromProcessField: fields[c.process]),
                  let bytesIn = UInt64(fields[c.bytesIn]), let bytesOut = UInt64(fields[c.bytesOut]) else { continue }
            var counters = result[pid] ?? Counters(bytesIn: 0, bytesOut: 0)
            counters.bytesIn &+= bytesIn
            counters.bytesOut &+= bytesOut
            if let pi = c.packetsIn, let po = c.packetsOut, let a = UInt64(fields[pi]), let b = UInt64(fields[po]) {
                counters.packetsIn = (counters.packetsIn ?? 0) &+ a
                counters.packetsOut = (counters.packetsOut ?? 0) &+ b
            }
            result[pid] = counters
        }
        return columns == nil ? nil : result
    }

    /// 「Google Chrome He.12345」→ 12345。
    public static func pid(fromProcessField field: String) -> Int32? {
        guard let dot = field.lastIndex(of: ".") else { return nil }
        let digits = field[field.index(after: dot)...]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return Int32(digits)
    }
}

/// 把「当前连接的累计字节数」（连接关闭后会变小）转换成单调递增的累计值：
/// 只累加正向增量，变小时视为新的基准。
public struct MonotonicCounterAccumulator<Key: Hashable>: Sendable where Key: Sendable {
    private var lastRaw: [Key: UInt64] = [:]
    private var accumulated: [Key: UInt64] = [:]

    public init() {}

    /// 首次看到的计数不能直接算作新增，除非前一次成功采样已确认该键为零。
    @discardableResult
    public mutating func update(_ raw: [Key: UInt64], previouslyZero: Set<Key> = []) -> [Key: UInt64] {
        var nextRaw: [Key: UInt64] = [:]
        var nextAcc: [Key: UInt64] = [:]
        nextRaw.reserveCapacity(raw.count)
        for (key, value) in raw {
            var acc = accumulated[key] ?? 0
            if let before = lastRaw[key] {
                if value > before { acc &+= value - before }
            } else if previouslyZero.contains(key) {
                acc &+= value
            }
            nextRaw[key] = value
            nextAcc[key] = acc
        }
        // 本次没有出现的键（连接全部关闭）保留累计值，原始基准清零。
        for (key, acc) in accumulated where raw[key] == nil {
            nextAcc[key] = acc
            nextRaw[key] = 0
        }
        lastRaw = nextRaw
        accumulated = nextAcc
        return nextAcc
    }

    public var values: [Key: UInt64] { accumulated }

    /// 暂停更新后保留已测的累计值，但不把暂停期的增长算在恢复后的第一轮。
    public mutating func resetBaseline() { lastRaw.removeAll(keepingCapacity: true) }

    /// 删除不再存在的键。
    public mutating func retain(_ keys: Set<Key>) {
        // 两个字典在 update 中始终写入相同的键。进程未退出时复用现有存储。
        guard accumulated.keys.contains(where: { !keys.contains($0) }) else { return }
        lastRaw = lastRaw.filter { keys.contains($0.key) }
        accumulated = accumulated.filter { keys.contains($0.key) }
    }
}

// MARK: - 打开的文件和端口

public struct OpenFileEntry: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable {
        case file, directory, socketTCP, socketUDP, socketUnix, socketOther, pipe, kqueue, other

        public var title: String {
            switch self {
            case .file: return L("文件")
            case .directory: return L("目录")
            case .socketTCP: return "TCP"
            case .socketUDP: return "UDP"
            case .socketUnix: return L("Unix 套接字")
            case .socketOther: return L("套接字")
            case .pipe: return L("管道")
            case .kqueue: return "kqueue"
            case .other: return L("其他")
            }
        }
    }

    public var id: Int32 { fd }
    public var fd: Int32
    public var kind: Kind
    public var detail: String

    public init(fd: Int32, kind: Kind, detail: String) {
        self.fd = fd
        self.kind = kind
        self.detail = detail
    }
}

/// 单个进程的内存构成（通过逐个内存区域统计，开销较大，只在检查器中按需计算）。
public struct ProcessMemoryBreakdown: Sendable, Equatable {
    public var privateBytes: UInt64
    public var sharedBytes: UInt64
    public var residentBytes: UInt64
    public var virtualBytes: UInt64
    public var regionCount: Int

    public init(privateBytes: UInt64, sharedBytes: UInt64, residentBytes: UInt64, virtualBytes: UInt64, regionCount: Int) {
        self.privateBytes = privateBytes
        self.sharedBytes = sharedBytes
        self.residentBytes = residentBytes
        self.virtualBytes = virtualBytes
        self.regionCount = regionCount
    }
}

// MARK: - 电池

// JSON 和 IOKit 都可能把布尔值桥接成 NSNumber，不能把 false 当作真实的 0%。
private func batteryNumber(_ value: Any?) -> NSNumber? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number
}

/// 系统信息中的健康度与当前剩余电量是不同指标。
public struct BatteryHealthReport: Sendable, Equatable {
    public let condition: String?
    public let maximumCapacity: Int?
    public let cycles: Int?

    public static func parse(_ data: Data) -> BatteryHealthReport? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["SPPowerDataType"] as? [[String: Any]],
              let health = entries.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let condition = (health["sppower_battery_health"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = health["sppower_battery_health_maximum_capacity"]
        let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let capacity = (batteryNumber(raw) as? Int) ?? text.flatMap { value in
            let number = value.hasSuffix("%") || value.hasSuffix("％") ? String(value.dropLast()) : value
            return Int(number.trimmingCharacters(in: .whitespaces))
        }
        let percent = capacity.flatMap { (0...100).contains($0) ? $0 : nil }
        let name = condition.flatMap { $0.isEmpty ? nil : $0 }
        guard name != nil || percent != nil else { return nil }
        let cycles = (batteryNumber(health["sppower_battery_cycle_count"]) as? Int).flatMap { $0 >= 0 ? $0 : nil }
        return BatteryHealthReport(condition: name, maximumCapacity: percent, cycles: cycles)
    }

    public static func localizedCondition(_ value: String) -> String {
        switch value.lowercased() {
        case "good", "normal": return L("正常")
        case "fair": return L("一般@@电池")
        case "poor": return L("较差@@电池")
        case "service recommended", "service battery": return L("建议维修")
        case "check battery": return L("检查电池")
        case "permanent battery failure": return L("电池永久故障")
        default: return value
        }
    }
}

public struct BatteryStatus: Sendable, Equatable {
    public enum PowerSource: String, Sendable {
        case ac, battery, unknown

        public var title: String {
            switch self {
            case .ac: return L("电源适配器")
            case .battery: return L("电池")
            case .unknown: return L("未知")
            }
        }
    }

    /// 充电状态。不只看 IOPowerSources 的 Is Charging：它在「优化电池充电」「充电上限」暂停充电、
    /// 或系统还在判断时会是 false。电池控制器报告的电流（正数为充入）是更直接的依据。
    public enum ChargeState: String, Sendable, Equatable {
        /// 接着电源、电流正在充入。
        case charging
        /// 接着电源、已经充满。
        case charged
        /// 接着电源但没有充电（优化电池充电、充电上限，或电源功率不足）。
        case notCharging
        /// 使用电池。
        case discharging
    }

    /// 电量等级，决定电池图标的颜色。
    public enum Level: Sendable, Equatable {
        case critical, low, medium, high
    }

    public var name: String
    public var chargePercent: Double
    public var powerSource: PowerSource
    public var chargeState: ChargeState
    /// 剩余使用时间（使用电池时）或充满所需时间（充电时）；系统正在估算时为 `.pending`。
    public var timeRemaining: Measured<TimeInterval>
    public var health: String?
    /// 电池电流（毫安，正数为充入、负数为放出），来自电池控制器；读不到时为 nil。
    public var amperage: Int?
    /// 电池电压（伏）。
    public var voltage: Double?
    public var cycleCount: Int?
    /// 电池温度（°C）。
    public var temperature: Double?
    /// 低电量模式。
    public var lowPowerMode: Bool

    public init(name: String, chargePercent: Double, powerSource: PowerSource, chargeState: ChargeState,
                timeRemaining: Measured<TimeInterval>, health: String?, amperage: Int? = nil, voltage: Double? = nil,
                cycleCount: Int? = nil, temperature: Double? = nil, lowPowerMode: Bool = false) {
        self.name = name
        self.chargePercent = chargePercent
        self.powerSource = powerSource
        self.chargeState = chargeState
        self.timeRemaining = timeRemaining
        self.health = health
        self.amperage = amperage
        self.voltage = voltage
        self.cycleCount = cycleCount
        self.temperature = temperature
        self.lowPowerMode = lowPowerMode
    }

    public var isCharging: Bool { chargeState == .charging }
    public var isCharged: Bool { chargeState == .charged }
    public var isOnExternalPower: Bool { chargeState != .discharging }

    /// 电池功率（瓦，正数为充入）；电流或电压读不到时为 nil。
    public var power: Double? {
        guard let amperage, let voltage else { return nil }
        return Double(amperage) / 1000 * voltage
    }

    public var level: Level {
        switch chargePercent {
        case ..<10: return .critical
        case ..<20: return .low
        case ..<50: return .medium
        default: return .high
        }
    }

    /// 电池控制器（AppleSmartBattery）里用到的键。
    public static let smartBatteryKeys = ["ExternalConnected", "IsCharging", "FullyCharged", "InstantAmperage", "Amperage",
                                          "Voltage", "CycleCount", "Temperature"]

    /// IOPS 为摄氏度，AppleSmartBattery 的 Temperature 为百分之一摄氏度。
    private static func temperatureCelsius(_ d: [String: Any], _ b: [String: Any]?) -> Double? {
        if let c = batteryNumber(d["Temperature"])?.doubleValue, c.isFinite, c > 0, c < 80 { return c }
        guard let raw = batteryNumber(b?["Temperature"])?.doubleValue else { return nil }
        let c = raw / 100
        return c.isFinite && c > 0 && c < 80 ? c : nil
    }

    /// 由 IOPowerSources 的描述字典（键名见 IOPSKeys.h，公开头文件）和电池控制器的属性构造。
    public static func from(description d: [String: Any], smartBattery b: [String: Any]? = nil, lowPowerMode: Bool = false) -> BatteryStatus? {
        if let type = d["Type"] as? String {
            guard type == "InternalBattery" else { return nil }
        } else if d["Current Capacity"] == nil { return nil }
        guard (d["Is Present"] as? Bool) ?? true else { return nil }
        let current = (d["Current Capacity"] as? NSNumber)?.doubleValue ?? 0
        let max = (d["Max Capacity"] as? NSNumber)?.doubleValue ?? 100
        let percent = Swift.min(100, Swift.max(0, max > 0 ? current / max * 100 : 0))
        let state = d["Power Source State"] as? String
        var source: PowerSource = state == "AC Power" ? .ac : (state == "Battery Power" ? .battery : .unknown)
        let external = (b?["ExternalConnected"] as? Bool) ?? false
        if source != .ac && external { source = .ac }
        let amperage = signedInteger(b?["InstantAmperage"]) ?? signedInteger(b?["Amperage"])
        let charging = ((d["Is Charging"] as? Bool) ?? false) || ((b?["IsCharging"] as? Bool) ?? false)
        let charged = ((d["Is Charged"] as? Bool) ?? false) || ((b?["FullyCharged"] as? Bool) ?? false)

        let chargeState: ChargeState
        if source != .ac {
            chargeState = .discharging
        } else if charging || (amperage ?? 0) > 20 {
            // 系统说在充电，或者确实有电流在充入（Is Charging 偶尔滞后）。
            chargeState = charged && (amperage ?? 0) <= 20 ? .charged : .charging
        } else if charged || percent >= 100 {
            chargeState = .charged
        } else {
            chargeState = .notCharging
        }

        let minutesKey = chargeState == .charging ? "Time to Full Charge" : "Time to Empty"
        var remaining: Measured<TimeInterval> = .unavailable
        if let minutes = (d[minutesKey] as? NSNumber)?.intValue {
            if minutes < 0 {
                remaining = .pending
            } else if chargeState == .charged || chargeState == .notCharging {
                remaining = .unavailable
            } else {
                remaining = .value(TimeInterval(minutes * 60))
            }
        }
        let millivolts = (b?["Voltage"] as? NSNumber)?.doubleValue
        let health = ["BatteryHealth", "BatteryHealthCondition"].lazy.compactMap { key in
            (d[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.isEmpty }
        return BatteryStatus(
            name: (d["Name"] as? String) ?? L("电池"),
            chargePercent: percent,
            powerSource: source,
            chargeState: chargeState,
            timeRemaining: remaining,
            health: health,
            amperage: amperage,
            voltage: millivolts.flatMap { $0 > 0 ? $0 / 1000 : nil },
            cycleCount: (batteryNumber(b?["CycleCount"]) as? Int).flatMap { $0 >= 0 ? $0 : nil },
            temperature: temperatureCelsius(d, b),
            lowPowerMode: lowPowerMode
        )
    }

    /// IORegistry 里的有符号电流有时以无符号 64 位整数的形式出现（例如 -500 变成 18446744073709551116）。
    static func signedInteger(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber else { return nil }
        let u = n.uint64Value
        let s = Int64(bitPattern: u)
        if abs(s) < 100_000 { return Int(s) }
        let i = n.int64Value
        return abs(i) < 100_000 ? Int(i) : nil
    }

    public var stateTitle: String {
        switch chargeState {
        case .charging: return L("正在充电")
        case .charged: return L("已充满")
        case .notCharging: return L("已接通电源，未充电")
        case .discharging: return lowPowerMode ? L("正在使用电池（低电量模式）") : L("正在使用电池")
        }
    }
}
