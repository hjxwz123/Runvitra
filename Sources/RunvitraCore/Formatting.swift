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
        return days > 0 ? L("\(days) 天 \(clock)") : clock
    }

    /// 毫秒级延迟。
    public static func latency(_ seconds: Double) -> String {
        let ms = seconds * 1000
        return ms < 10 ? fixed(ms, 2) + " ms" : fixed(ms, 1) + " ms"
    }

    /// 活动监视器风格的 CPU 时间：「1:02:03.45」「2:03.45」「3.45」。
    public static func cpuTime(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds)
        let hundredths = Int((s * 100).rounded(.down)) % 100
        let total = Int(s.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        let frac = (hundredths < 10 ? "0" : "") + String(hundredths)
        if h > 0 { return "\(h):" + two(m) + ":" + two(sec) + "." + frac }
        if m > 0 { return "\(m):" + two(sec) + "." + frac }
        return "\(sec)." + frac
    }

    private static func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }

    /// 功率：毫瓦 → 「850 mW」「1.25 W」。
    public static func power(milliwatts: Double) -> String {
        let mw = max(0, milliwatts)
        if mw < 1000 { return fixed(mw, mw < 10 ? 1 : 0) + " mW" }
        return fixed(mw / 1000, 2) + " W"
    }

    /// 带方向的功率（电池充放电）：「+18.9 W」「−7.2 W」。
    public static func signedWatts(_ watts: Double) -> String {
        let sign = watts > 0 ? "+" : (watts < 0 ? "−" : "")
        return sign + fixed(abs(watts), 1) + " W"
    }

    /// 能量统一用 Wh 显示；最多 6 位小数，低于显示精度时明确标出，不把非零值伪装成 0。
    public static func energy(joules: Double) -> String {
        guard joules.isFinite, joules >= 0 else { return "—" }
        if joules == 0 { return "0 Wh" }
        let wh = joules / 3600
        if wh < 0.000001 { return "<0.000001 Wh" }
        let order = Int(floor(log10(wh)))
        let digits = max(4, min(6, 6 - order))
        let minimumDigits = max(4, min(6, -order))
        var value = fixed(wh, digits)
        if let point = value.firstIndex(of: ".") {
            while value.count - value.distance(from: value.startIndex, to: point) - 1 > minimumDigits, value.last == "0" {
                value.removeLast()
            }
        }
        return value + " Wh"
    }

    /// 带千位分隔的整数。
    public static func count(_ value: UInt64) -> String {
        let digits = String(value)
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return out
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
