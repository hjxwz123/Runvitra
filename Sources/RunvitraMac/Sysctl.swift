import Darwin
import Foundation

/// sysctl 的小工具。所有函数在读取失败时返回 nil，不抛出。
public enum Sysctl {
    public static func int64(_ name: String) -> Int64? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0, size <= 8 else { return nil }
        if size == 4 {
            var v: Int32 = 0
            var s = MemoryLayout<Int32>.size
            guard sysctlbyname(name, &v, &s, nil, 0) == 0 else { return nil }
            return Int64(v)
        }
        var v: Int64 = 0
        var s = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &v, &s, nil, 0) == 0 else { return nil }
        return v
    }

    public static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// 读取一个固定大小的结构体。
    public static func value<T>(_ name: String, as type: T.Type, initial: T) -> T? {
        var v = initial
        var size = MemoryLayout<T>.size
        guard sysctlbyname(name, &v, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return v
    }

    public static func bootDate() -> Date? {
        guard let tv = value("kern.boottime", as: timeval.self, initial: timeval()) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }
}

/// 字节元组（C 的定长 char 数组）转字符串。
enum CStringTuple {
    static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw -> String in
            let bytes = raw.bindMemory(to: UInt8.self)
            let end = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: UnsafeBufferPointer(rebasing: bytes[0..<end]), as: UTF8.self)
        }
    }
}
