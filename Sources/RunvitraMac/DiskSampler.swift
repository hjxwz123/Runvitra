import Foundation
import IOKit
import RunvitraCore

/// 磁盘 I/O 计数（IOKit IOBlockStorageDriver 的 Statistics 字典，键名见
/// IOKit/storage/IOBlockStorageDriver.h，属于公开头文件）与卷容量。
public final class DiskSampler {
    private var nameCache: [UInt64: DiskName] = [:]

    struct DiskName {
        var bsd: String?
        var name: String
        var isInternal: Bool?
    }

    public init() {}

    public func sample() -> [DiskDeviceCounters] {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOBlockStorageDriver"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var result: [DiskDeviceCounters] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = IOKitUtil.property(service, "Statistics") as? [String: Any] else { continue }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)

            let info: DiskName
            if let cached = nameCache[entryID] {
                info = cached
            } else {
                let bsd = IOKitUtil.searchChildren(service, "BSD Name") as? String
                let characteristics = IOKitUtil.searchParents(service, "Device Characteristics") as? [String: Any]
                let product = (characteristics?["Product Name"] as? String)?.trimmingCharacters(in: .whitespaces)
                let protocolInfo = IOKitUtil.searchParents(service, "Protocol Characteristics") as? [String: Any]
                let location = protocolInfo?["Physical Interconnect Location"] as? String
                let isInternal: Bool? = location.map { $0 == "Internal" }
                info = DiskName(bsd: bsd, name: product ?? bsd ?? L("磁盘"), isInternal: isInternal)
                nameCache[entryID] = info
            }

            func number(_ key: String) -> UInt64 {
                (stats[key] as? NSNumber)?.uint64Value ?? 0
            }
            result.append(DiskDeviceCounters(
                id: info.bsd ?? "io-\(entryID)",
                name: info.name,
                bytesRead: number("Bytes (Read)"),
                bytesWritten: number("Bytes (Write)"),
                operationsRead: number("Operations (Read)"),
                operationsWritten: number("Operations (Write)"),
                readTimeNanos: number("Total Time (Read)"),
                writeTimeNanos: number("Total Time (Write)"),
                isInternal: info.isInternal
            ))
        }
        return result.sorted { $0.id.compare($1.id, options: .numeric) == .orderedAscending }
    }

    /// 已挂载的可见卷。
    public static func volumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return [] }
        var result: [VolumeInfo] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), let total = values.volumeTotalCapacity, total > 0 else { continue }
            let available: Int64
            if let important = values.volumeAvailableCapacityForImportantUsage {
                available = important
            } else {
                available = Int64(values.volumeAvailableCapacity ?? 0)
            }
            result.append(VolumeInfo(
                name: values.volumeName ?? url.lastPathComponent,
                path: url.path,
                totalBytes: UInt64(total),
                availableBytes: UInt64(max(0, available)),
                isInternal: values.volumeIsInternal,
                isRoot: values.volumeIsRootFileSystem ?? (url.path == "/")
            ))
        }
        return result.sorted { ($0.isRoot ? 0 : 1, $0.name) < ($1.isRoot ? 0 : 1, $1.name) }
    }
}

enum IOKitUtil {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func searchChildren(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively))
    }

    static func searchParents(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }

    static func className(_ entry: io_registry_entry_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IOObjectGetClass(entry, &buffer) == KERN_SUCCESS else { return nil }
        return String(cString: buffer)
    }
}
