import Foundation

/// RFC 4180 CSV 写入。
public enum CSVWriter {
    public static func escape(_ field: String) -> String {
        let needsQuotes = field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
            || field.hasPrefix(" ") || field.hasSuffix(" ")
        let body = field.replacingOccurrences(of: "\"", with: "\"\"")
        return needsQuotes ? "\"\(body)\"" : body
    }

    /// 防止电子表格把以 = + - @ 开头的文本当公式执行（CSV 注入）。数字不受影响。
    public static func neutralizeFormula(_ field: String) -> String {
        guard let first = field.first, "=+-@\t\r".contains(first) else { return field }
        if Double(field) != nil { return field }
        return "'" + field
    }

    public static func row(_ fields: [String]) -> String {
        fields.map { escape(neutralizeFormula($0)) }.joined(separator: ",")
    }

    public static func document(header: [String], rows: [[String]], includeBOM: Bool) -> String {
        var lines = [row(header)]
        lines.append(contentsOf: rows.map(row))
        let body = lines.joined(separator: "\r\n") + "\r\n"
        return includeBOM ? "\u{FEFF}" + body : body
    }
}

/// 把当前进程快照导出为 CSV。
///
/// 数值列只写数字（字节、字节/秒、百分比数值），便于电子表格计算；读不到的值写成
/// 状态词：`pending`（等待首次采样）、`denied`（权限不足）、`unsupported`（不支持）、
/// `unavailable`（读取失败）。`listening_ports` 写成 `tcp/*:3000;udp/*:5353`，没有监听端口时为空。
/// `metrics_source` 为 `libproc+top` 时，CPU、内存、线程中读不到的部分由系统 top 工具补上。
public enum ProcessCSVExporter {
    public static let header = [
        "name", "pid", "ppid", "user", "uid", "category", "app_group",
        "cpu_percent", "cpu_percent_mode", "cpu_time_seconds", "memory_bytes", "resident_bytes",
        "disk_read_bytes_per_sec", "disk_write_bytes_per_sec", "disk_read_total_bytes", "disk_write_total_bytes",
        "threads", "network_receive_bytes_per_sec", "network_send_bytes_per_sec",
        "network_received_total_bytes", "network_sent_total_bytes", "gpu_percent", "gpu_time_seconds",
        "idle_wakeups_per_sec", "cpu_power_mw", "energy_total_joules", "preventing_sleep", "sandboxed",
        "peak_memory_bytes", "virtual_memory_bytes", "nice", "architecture", "start_time_utc", "path",
        "listening_ports", "established_tcp_connections",
        "compressed_memory_bytes", "purgeable_memory_bytes", "mach_ports", "power_score",
        "network_packets_in_total", "network_packets_out_total",
        "metrics_source",
    ]

    public static func statusToken(_ status: MeasurementStatus) -> String {
        switch status {
        case .measured: return ""
        case .pending: return "pending"
        case .denied: return "denied"
        case .unsupported: return "unsupported"
        case .unavailable: return "unavailable"
        }
    }

    static func cell<V>(_ m: Measured<V>, _ f: (V) -> String) -> String {
        if let v = m.value { return f(v) }
        return statusToken(m.status)
    }

    public static func rows(sections: [ProcessSection], cpuMode: CPUPercentMode, logicalCores: Int) -> [[String]] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = TimeZone(identifier: "UTC")
        var rows: [[String]] = []
        for section in sections {
            for item in section.items {
                let groupName: String
                if case .group(let g) = item { groupName = g.app.name } else { groupName = "" }
                for r in item.records {
                    rows.append([
                        r.name,
                        String(r.pid),
                        String(r.parentPID),
                        r.userName,
                        String(r.uid),
                        section.category.rawValue,
                        groupName,
                        cell(r.cpuCorePercent) { Format.fixed(cpuMode.convert(corePercent: $0, logicalCores: logicalCores), 2) },
                        cpuMode.rawValue,
                        cell(r.cpuTimeTotal) { Format.fixed($0, 3) },
                        cell(r.memoryFootprint) { String($0) },
                        cell(r.residentMemory) { String($0) },
                        cell(r.diskReadRate) { Format.fixed($0, 0) },
                        cell(r.diskWriteRate) { Format.fixed($0, 0) },
                        cell(r.diskReadTotal) { String($0) },
                        cell(r.diskWriteTotal) { String($0) },
                        cell(r.threadCount) { String($0) },
                        cell(r.activity.networkReceiveRate) { Format.fixed($0, 0) },
                        cell(r.activity.networkSendRate) { Format.fixed($0, 0) },
                        cell(r.activity.networkReceivedTotal) { String($0) },
                        cell(r.activity.networkSentTotal) { String($0) },
                        cell(r.activity.gpuPercent) { Format.fixed($0, 2) },
                        cell(r.activity.gpuTimeTotal) { Format.fixed($0, 3) },
                        cell(r.activity.idleWakeupsRate) { Format.fixed($0, 2) },
                        cell(r.activity.cpuPowerMilliwatts) { Format.fixed($0, 1) },
                        cell(r.activity.energyTotalJoules) { Format.fixed($0, 3) },
                        cell(r.activity.preventsSleep) { $0 ? "yes" : "no" },
                        cell(r.activity.sandboxed) { $0 ? "yes" : "no" },
                        cell(r.activity.peakFootprint) { String($0) },
                        cell(r.activity.virtualSize) { String($0) },
                        r.nice.map(String.init) ?? "",
                        r.architecture.rawValue,
                        iso.string(from: r.startDate),
                        r.executablePath ?? "",
                        cell(r.activity.ports) { $0.csvValue },
                        cell(r.activity.ports) { String($0.establishedTCP) },
                        cell(r.activity.compressedMemory) { String($0) },
                        cell(r.activity.purgeableMemory) { String($0) },
                        cell(r.activity.machPorts) { String($0) },
                        cell(r.activity.powerScore) { Format.fixed($0, 1) },
                        cell(r.activity.networkPacketsInTotal) { String($0) },
                        cell(r.activity.networkPacketsOutTotal) { String($0) },
                        r.topFilledFields.isEmpty ? "libproc" : "libproc+top",
                    ])
                }
            }
        }
        return rows
    }

    public static func export(sections: [ProcessSection], cpuMode: CPUPercentMode, logicalCores: Int, includeBOM: Bool = true) -> String {
        CSVWriter.document(header: header, rows: rows(sections: sections, cpuMode: cpuMode, logicalCores: logicalCores), includeBOM: includeBOM)
    }
}
