import Foundation

/// 与区域设置无关的格式化（小数点固定为「.」），保证测试结果稳定。
public enum Format {
    /// 字节数，二进制单位（1 KB = 1024 B），与 Windows 任务管理器一致。
    public static func bytes(_ value: UInt64) -> String {
        bytes(Double(value))
    }

    public static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = max(0, value)
        var i = 0
        while v >= 1024 && i < units.count - 1 {
            v /= 1024
            i += 1
        }
        if i == 0 { return "\(Int(v)) B" }
        return fixed(v, v >= 100 ? 0 : (v >= 10 ? 1 : 2)) + " " + units[i]
    }

    /// 存储容量，十进制单位（1 GB = 10^9 B），与访达一致。
    public static func decimalBytes(_ value: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = Double(value)
        var i = 0
        while v >= 1000 && i < units.count - 1 {
            v /= 1000
            i += 1
        }
        if i == 0 { return "\(value) B" }
        return fixed(v, v >= 100 ? 0 : 1) + " " + units[i]
    }

    /// 字节速率。
    public static func byteRate(_ bytesPerSecond: Double) -> String {
        bytesWithUnit(bytesPerSecond) + "/s"
    }

    /// 网络速率，按比特（Kbps、Mbps），十进制，与 Windows 任务管理器一致。
    public static func bitRate(_ bytesPerSecond: Double) -> String {
        let bits = max(0, bytesPerSecond) * 8
        let units = ["bps", "Kbps", "Mbps", "Gbps", "Tbps"]
        var v = bits
        var i = 0
        while v >= 1000 && i < units.count - 1 {
            v /= 1000
            i += 1
        }
        if i == 0 { return "\(Int(v.rounded())) bps" }
        return fixed(v, v >= 100 ? 0 : 1) + " " + units[i]
    }

    /// 百分比，保留一位小数。
    public static func percent(_ value: Double, digits: Int = 1) -> String {
        fixed(value, digits) + "%"
    }

    /// 时长：`1:02:03`；超过一天：`3 天 4:05:06`。
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let days = total / 86400
        let h = (total % 86400) / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let clock = String(format: "%d:%02d:%02d", h, m, s)
        return days > 0 ? "\(days) 天 \(clock)" : clock
    }

    /// 毫秒级延迟。
    public static func latency(_ seconds: Double) -> String {
        let ms = seconds * 1000
        return ms < 10 ? fixed(ms, 2) + " ms" : fixed(ms, 1) + " ms"
    }

    public static func fixed(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    private static func bytesWithUnit(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, value)
        var i = 0
        while v >= 1024 && i < units.count - 1 {
            v /= 1024
            i += 1
        }
        if i == 0 { return "\(Int(v.rounded())) B" }
        return fixed(v, v >= 100 ? 0 : 1) + " " + units[i]
    }
}

extension Format {
    /// 把 Measured 格式化成表格文字：有值时用 `formatter`，没有值时用状态短语。
    public static func measured<V>(_ m: Measured<V>, _ formatter: (V) -> String) -> String {
        if let v = m.value { return formatter(v) }
        return m.status.shortLabel
    }
}
