import SwiftUI
import RunvitraCore

/// 进程页的「透镜」：同一张进程表，换一组列、排序和底部汇总来看不同资源。
/// 合并了 Windows 任务管理器的「进程 / 详细信息」与活动监视器的七个标签。
enum ProcessLens: String, CaseIterable, Identifiable {
    case overview, cpu, memory, energy, disk, network, gpu

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L("概览")
        case .cpu: return "CPU"
        case .memory: return L("内存")
        case .energy: return L("能耗")
        case .disk: return L("磁盘")
        case .network: return L("网络")
        case .gpu: return "GPU"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .energy: return "bolt.fill"
        case .disk: return "internaldrive"
        case .network: return "arrow.up.arrow.down"
        case .gpu: return "cube.transparent"
        }
    }

    var color: Color {
        switch self {
        case .overview: return Theme.accent
        case .cpu: return Theme.cpu
        case .memory: return Theme.memory
        case .energy: return Theme.energy
        case .disk: return Theme.diskRead
        case .network: return Theme.netReceive
        case .gpu: return Theme.gpu
        }
    }

    /// 默认显示的列。
    var defaultColumns: Set<String> {
        switch self {
        case .overview: return ["name", "trend", "cpu", "memory", "diskRate", "netRate", "gpu", "ports", "pid", "user"]
        case .cpu: return ["name", "trend", "cpu", "cpuTime", "threads", "wakeups", "gpu", "kind", "pid", "user"]
        case .memory: return ["name", "memory", "compressed", "realMemory", "peakMemory", "purgeable", "threads", "machPorts", "pid", "user"]
        case .energy: return ["name", "powerScore", "power", "energy", "sleep", "sandbox", "kind", "pid", "user"]
        case .disk: return ["name", "readRate", "writeRate", "readTotal", "writeTotal", "kind", "pid", "user"]
        case .network: return ["name", "sendRate", "recvRate", "sentTotal", "recvTotal", "packetsOut", "packetsIn", "ports", "pid", "user"]
        case .gpu: return ["name", "gpu", "gpuTime", "windowed", "kind", "pid", "user"]
        }
    }

    var defaultSort: ProcessSortKey {
        switch self {
        case .overview, .cpu: return .cpu
        case .memory: return .memory
        case .energy: return .powerScore
        case .disk: return .disk
        case .network: return .network
        case .gpu: return .gpu
        }
    }
}

/// 进程表的排列方式。
enum ProcessLayout: String, CaseIterable, Identifiable {
    /// 按应用 / 后台进程 / 系统进程分段，辅助进程收在应用下面。
    case grouped
    /// 以 PID 为中心的平铺列表。
    case flat
    /// 按父子关系的进程树。
    case tree

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grouped: return L("按类型分组")
        case .flat: return L("平铺列表")
        case .tree: return L("进程树")
        }
    }

    var symbol: String {
        switch self {
        case .grouped: return "square.stack.3d.up"
        case .flat: return "list.bullet"
        case .tree: return "list.bullet.indent"
        }
    }
}
