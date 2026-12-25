import Foundation
import RunvitraSMC
#if os(macOS)
import Darwin
#endif

/// AppleSMC 连接。读取不需要 root；写入只有 root 才会成功。
/// 不是线程安全的：同一个实例只在一个队列上使用。
public final class SMCClient {
    private let connection: UInt32
    private static let hardwareModel: String = {
        #if os(macOS)
        var count = 0
        guard sysctlbyname("hw.model", nil, &count, nil, 0) == 0, count > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: count)
        guard sysctlbyname("hw.model", &buffer, &count, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
        #else
        return ""
        #endif
    }()
    /// 键的类型和大小（读一次后缓存，之后每次读取只需一次调用）；不存在的键也记下来，不反复查。
    private var keyInfo: [String: (type: String, size: UInt32)] = [:]
    private var missingKeys = Set<String>()

    /// 没有 AppleSMC（虚拟机、非 Apple 平台）时返回 nil。
    public init?() {
        var c: UInt32 = 0
        guard rv_smc_open(&c) == 0, c != 0 else { return nil }
        connection = c
    }

    deinit { rv_smc_close(connection) }

    public func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        guard key.utf8.count == 4, !missingKeys.contains(key) else { return nil }
        let info: (type: String, size: UInt32)
        if let cached = keyInfo[key] {
            info = cached
        } else {
            var type = [CChar](repeating: 0, count: 5)
            var size: UInt32 = 0
            guard key.withCString({ rv_smc_key_info(connection, $0, &type, &size) }) == 0 else {
                missingKeys.insert(key)
                return nil
            }
            info = (String(decoding: type.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self), size)
            keyInfo[key] = info
        }
        guard info.size <= 32 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard key.withCString({ rv_smc_read_sized(connection, $0, info.size, &bytes) }) == 0 else { return nil }
        return (info.type, Array(bytes.prefix(Int(info.size))))
    }

    /// 返回 0 表示成功。
    @discardableResult
    public func write(_ key: String, _ bytes: [UInt8]) -> Int32 {
        guard key.utf8.count == 4 else { return -1 }
        return key.withCString { k in
            bytes.withUnsafeBufferPointer { b in
                rv_smc_write(connection, k, b.baseAddress, UInt32(b.count))
            }
        }
    }

    /// 全部键名。键很多（Apple 芯片上一两千个），只在需要时调用一次。
    public func allKeys() -> [String] {
        var count: UInt32 = 0
        guard rv_smc_key_count(connection, &count) == 0 else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(Int(min(count, 4096)))
        var name = [CChar](repeating: 0, count: 5)
        for i in 0..<min(count, 4096) where rv_smc_key_at(connection, i, &name) == 0 {
            keys.append(String(decoding: name.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return keys
    }

    public func temperatureKeys() -> [String] {
        if let keys = FanReader.liveTemperatureKeys(forModel: Self.hardwareModel) { return keys }
        return allKeys().filter { key in
            guard key.hasPrefix("T"), let v = read(key), FanReader.isTemperatureKey(key, type: v.type),
                  let c = SMCValue.decode(type: v.type, bytes: v.bytes) else { return false }
            return SMCValue.isPlausibleTemperature(c)
        }
    }

    public func snapshot(temperatureKeys: [String]) -> ThermalSnapshot {
        let read: FanReader.KeyRead = { [self] key in self.read(key) }
        let fans = FanReader.fans(read)
        let temps = temperatureKeys.compactMap { FanReader.value($0, read) }
        let batteryTemperatures = ["TB1T", "TB2T"].compactMap { FanReader.value($0, read) }.filter {
            $0.isFinite && $0 > 0 && $0 < 80
        }
        let batteryTemperature = batteryTemperatures.isEmpty ? nil : batteryTemperatures.reduce(0, +) / Double(batteryTemperatures.count)
        return ThermalSnapshot(available: true, fans: fans, temperature: TemperatureSummary.make(temps),
                               batteryTemperature: batteryTemperature, needsUnlock: self.read("Ftst") != nil)
    }
}
