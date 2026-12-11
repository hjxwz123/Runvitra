import Foundation
import RunvitraSMC

/// AppleSMC 连接。读取不需要 root；写入只有 root 才会成功。
/// 不是线程安全的：同一个实例只在一个队列上使用。
public final class SMCClient {
    private let connection: UInt32

    /// 没有 AppleSMC（虚拟机、非 Apple 平台）时返回 nil。
    public init?() {
        var c: UInt32 = 0
        guard rv_smc_open(&c) == 0, c != 0 else { return nil }
        connection = c
    }

    deinit { rv_smc_close(connection) }

    public func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        guard key.utf8.count == 4 else { return nil }
        var type = [CChar](repeating: 0, count: 5)
        var size: UInt32 = 0
        var bytes = [UInt8](repeating: 0, count: 32)
        let r = key.withCString { rv_smc_read(connection, $0, &type, &size, &bytes) }
        guard r == 0 else { return nil }
        let typeName = String(decoding: type.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (typeName, Array(bytes.prefix(Int(min(size, 32)))))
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

    /// 温度传感器键（读数可信的那些）。
    public func temperatureKeys() -> [String] {
        allKeys().filter { key in
            guard key.hasPrefix("T"), let v = read(key), FanReader.isTemperatureKey(key, type: v.type),
                  let c = SMCValue.decode(type: v.type, bytes: v.bytes) else { return false }
            return SMCValue.isPlausibleTemperature(c)
        }
    }

    public func snapshot(temperatureKeys: [String]) -> ThermalSnapshot {
        let read: FanReader.KeyRead = { [self] key in self.read(key) }
        let fans = FanReader.fans(read)
        let temps = temperatureKeys.compactMap { FanReader.value($0, read) }
        return ThermalSnapshot(available: true, fans: fans, temperature: TemperatureSummary.make(temps), needsUnlock: self.read("Ftst") != nil)
    }
}
