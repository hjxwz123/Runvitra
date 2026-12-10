import Darwin
import Foundation
import TaskScopeCore

/// 整机 CPU 与内存（Mach host 接口 + sysctl）。
public final class SystemSampler {
    private let host: host_t

    public init() {
        host = mach_host_self()
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    /// 每个逻辑核心的累计 tick。
    public func cpuTicks() -> [CPUTicks] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info else { return [] }
        defer {
            let size = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        let states = Int(CPU_STATE_MAX)
        var result: [CPUTicks] = []
        result.reserveCapacity(Int(cpuCount))
        for i in 0..<Int(cpuCount) {
            let base = i * states
            result.append(CPUTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ))
        }
        return result
    }

    public func memory() -> Measured<MemoryStats> {
        guard let total = Sysctl.int64("hw.memsize"), total > 0 else { return .unavailable }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(host, HOST_VM_INFO64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return .unavailable }

        var pageSize: vm_size_t = 0
        if host_page_size(host, &pageSize) != KERN_SUCCESS || pageSize == 0 {
            pageSize = vm_size_t(Sysctl.int64("hw.pagesize") ?? 4096)
        }

        var swapTotal: Measured<UInt64> = .unavailable
        var swapUsed: Measured<UInt64> = .unavailable
        if let swap = Sysctl.value("vm.swapusage", as: xsw_usage.self, initial: xsw_usage()) {
            swapTotal = .value(swap.xsu_total)
            swapUsed = .value(swap.xsu_used)
        }

        var pressure: Measured<MemoryPressure> = .unsupported
        if let level = Sysctl.int64("kern.memorystatus_vm_pressure_level") {
            switch level {
            case 1: pressure = .value(.normal)
            case 2: pressure = .value(.warning)
            case 4: pressure = .value(.critical)
            default: pressure = .unavailable
            }
        }

        return .value(MemoryStats.fromPageCounts(
            totalBytes: UInt64(total),
            pageSize: UInt64(pageSize),
            freePages: UInt64(stats.free_count),
            speculativePages: UInt64(stats.speculative_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            externalPages: UInt64(stats.external_page_count),
            internalPages: UInt64(stats.internal_page_count),
            swapTotal: swapTotal,
            swapUsed: swapUsed,
            pressure: pressure
        ))
    }

    public func loadAverage() -> [Double]? {
        var values = [Double](repeating: 0, count: 3)
        let n = getloadavg(&values, 3)
        return n == 3 ? values : nil
    }

    public static func cpuInfo() -> CPUInfo {
        let brand = Sysctl.string("machdep.cpu.brand_string") ?? Sysctl.string("hw.model") ?? "CPU"
        let logical = Int(Sysctl.int64("hw.logicalcpu") ?? Int64(ProcessInfo.processInfo.activeProcessorCount))
        let physical = Int(Sysctl.int64("hw.physicalcpu") ?? Int64(logical))
        var performance: Int?
        var efficiency: Int?
        if let levels = Sysctl.int64("hw.nperflevels"), levels >= 2 {
            performance = Sysctl.int64("hw.perflevel0.logicalcpu").map(Int.init)
            efficiency = Sysctl.int64("hw.perflevel1.logicalcpu").map(Int.init)
        }
        var frequency: Measured<UInt64> = .unsupported
        if let hz = Sysctl.int64("hw.cpufrequency"), hz > 0 {
            frequency = .value(UInt64(hz))
        }
        return CPUInfo(brand: brand, physicalCores: physical, logicalCores: logical, performanceCores: performance, efficiencyCores: efficiency, nominalFrequencyHz: frequency)
    }
}
