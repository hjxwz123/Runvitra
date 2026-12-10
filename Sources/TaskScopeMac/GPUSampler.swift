import Foundation
import IOKit
import Metal
import TaskScopeCore

/// GPU 信息。
///
/// - 名称、是否统一内存、是否低功耗：Metal（公开 API）。
/// - 利用率、GPU 内存占用：IOAccelerator 服务的 PerformanceStatistics 字典。这是驱动
///   报告的实测值，但字段名没有公开文档，可能随系统版本变化；字段不存在时显示「不支持」，
///   不做估算。
public final class GPUSampler {
    private struct DeviceInfo {
        var registryID: UInt64
        var name: String
        var unified: Bool
        var lowPower: Bool
        var removable: Bool
        var workingSet: UInt64
    }

    private let devices: [DeviceInfo]

    public init() {
        devices = MTLCopyAllDevices().map { d in
            DeviceInfo(
                registryID: d.registryID,
                name: d.name,
                unified: d.hasUnifiedMemory,
                lowPower: d.isLowPower,
                removable: d.isRemovable,
                workingSet: d.recommendedMaxWorkingSetSize
            )
        }
    }

    public func sample() -> [GPUDeviceSample] {
        var accelerators: [(id: UInt64, className: String?, stats: [String: Any])] = []
        var iterator: io_iterator_t = 0
        if let matching = IOServiceMatching("IOAccelerator"),
           IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
            var service = IOIteratorNext(iterator)
            while service != 0 {
                var entryID: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(service, &entryID)
                let stats = IOKitUtil.property(service, "PerformanceStatistics") as? [String: Any] ?? [:]
                accelerators.append((entryID, IOKitUtil.className(service), stats))
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            IOObjectRelease(iterator)
        }

        var result: [GPUDeviceSample] = []
        var usedAccelerators = Set<Int>()
        for (index, device) in devices.enumerated() {
            // 优先按 IORegistry ID 对应；只有一块 GPU 和一个加速器时直接对应。
            var match = accelerators.firstIndex { $0.id == device.registryID }
            if match == nil, devices.count == 1, accelerators.count == 1 { match = 0 }
            if let m = match { usedAccelerators.insert(m) }
            let stats = match.map { accelerators[$0].stats } ?? [:]
            result.append(Self.makeSample(
                id: "gpu-\(index)",
                name: device.name,
                stats: stats,
                unified: device.unified,
                lowPower: device.lowPower,
                removable: device.removable,
                workingSet: device.workingSet
            ))
        }
        // Metal 没有列出、但 IORegistry 有统计的加速器。
        for (index, acc) in accelerators.enumerated() where !usedAccelerators.contains(index) && !acc.stats.isEmpty {
            result.append(Self.makeSample(id: "acc-\(acc.id)", name: acc.className ?? "GPU", stats: acc.stats, unified: nil, lowPower: nil, removable: nil, workingSet: nil))
        }
        return result
    }

    private static func makeSample(id: String, name: String, stats: [String: Any], unified: Bool?, lowPower: Bool?, removable: Bool?, workingSet: UInt64?) -> GPUDeviceSample {
        func percent(_ key: String) -> Measured<Double> {
            guard let n = stats[key] as? NSNumber else { return .unsupported }
            return .value(min(100, max(0, n.doubleValue)))
        }
        func bytes(_ keys: [String]) -> Measured<UInt64> {
            for k in keys {
                if let n = stats[k] as? NSNumber { return .value(n.uint64Value) }
            }
            return .unsupported
        }
        var dedicatedTotal: Measured<UInt64> = .unsupported
        if unified != true, let used = (stats["vramUsedBytes"] as? NSNumber)?.uint64Value,
           let free = (stats["vramFreeBytes"] as? NSNumber)?.uint64Value {
            dedicatedTotal = .value(used + free)
        }
        return GPUDeviceSample(
            id: id,
            name: name,
            utilization: percent("Device Utilization %"),
            rendererUtilization: percent("Renderer Utilization %"),
            tilerUtilization: percent("Tiler Utilization %"),
            memoryInUse: bytes(["In use system memory", "vramUsedBytes"]),
            dedicatedMemoryTotal: dedicatedTotal,
            hasUnifiedMemory: unified,
            isLowPower: lowPower,
            isRemovable: removable,
            recommendedMaxWorkingSet: workingSet
        )
    }
}
