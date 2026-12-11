import SwiftUI
import RunvitraCore
import RunvitraMac

private enum PerfColor {
    static let cpu = Theme.cpu
    static let memory = Theme.memory
    static let diskRead = Theme.diskRead
    static let diskWrite = Theme.diskWrite
    static let netReceive = Theme.netReceive
    static let netSend = Theme.netSend
    static let gpu = Theme.gpu
}

/// 性能页：顶部一排设备磁贴（CPU、内存、每块磁盘、每个网络接口、GPU），下面是所选设备的图表和数据。
struct PerformanceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let devices = performance.devices
        let selected = devices.first { $0.id == model.performanceDevice } ?? .cpu
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(devices) { device in
                        DeviceTile(device: device, performance: performance, isSelected: device.id == selected.id) {
                            model.performanceDevice = device.id
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("设备")
            Divider()
            ScrollView {
                Group {
                    switch selected {
                    case .cpu: CPUDetail(performance: performance)
                    case .memory: MemoryDetail(performance: performance)
                    case .disk(let id): DiskDetail(performance: performance, id: id)
                    case .network(let id): NetworkDetail(performance: performance, id: id)
                    case .gpu(let id): GPUDetail(performance: performance, id: id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 1100, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// 设备磁贴：名称、当前值、一行说明和最近 60 次采样的小曲线。选中时用设备颜色描边。
private struct DeviceTile: View {
    let device: PerfDevice
    @ObservedObject var performance: PerformanceStore
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let info = DeviceSummary.make(device, performance)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: info.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(info.color)
                    Text(info.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(info.value)
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(info.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                Sparkline(values: info.values, color: info.color, yMax: info.yMax)
                    .frame(height: 26)
                    .padding(.top, 2)
            }
            .padding(10)
            .frame(width: 168, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(isSelected ? info.color.opacity(0.12) : Theme.groupFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(isSelected ? info.color.opacity(0.7) : Theme.hairline, lineWidth: isSelected ? 1.2 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(info.title)
        .accessibilityValue("\(info.value)，\(info.subtitle)")
        .accessibilityAddTraits(isSelected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
    }
}

private struct DeviceSummary {
    var title: String
    var symbol: String
    var value: String
    var subtitle: String
    var values: [Double?]
    var color: Color
    var yMax: Double?

    @MainActor
    static func make(_ device: PerfDevice, _ performance: PerformanceStore) -> DeviceSummary {
        let s = performance.system
        switch device {
        case .cpu:
            let value = Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) }
            let detail = Format.measured(s.cpu) { "用户 \(Format.percent($0.user * 100, digits: 0)) · 系统 \(Format.percent($0.system * 100, digits: 0))" }
            return DeviceSummary(title: "CPU", symbol: "cpu", value: value, subtitle: detail, values: performance.cpu.values, color: PerfColor.cpu, yMax: 100)
        case .memory:
            let value = Format.measured(s.memory) { Format.percent($0.usedFraction * 100, digits: 0) }
            let detail = Format.measured(s.memory) { "\(Format.bytes($0.usedBytes)) / \(Format.bytes($0.totalBytes))" }
            return DeviceSummary(title: "内存", symbol: "memorychip", value: value, subtitle: detail, values: performance.memory.values, color: PerfColor.memory, yMax: 100)
        case .disk(let id):
            let d = s.disks.first { $0.id == id }
            let read = d.map { Format.measured($0.readRate) { Format.byteRate($0) } } ?? "—"
            let write = d.map { Format.measured($0.writeRate) { Format.byteRate($0) } } ?? "—"
            return DeviceSummary(title: "磁盘 \(id)", symbol: "internaldrive", value: "读 \(read)", subtitle: "写 \(write)", values: Self.sum(performance.diskRead[id]?.values, performance.diskWrite[id]?.values), color: PerfColor.diskRead, yMax: nil)
        case .network(let id):
            let n = s.interfaces.first { $0.id == id }
            let rx = n.map { Format.measured($0.receiveRate) { Format.bitRate($0) } } ?? "—"
            let tx = n.map { Format.measured($0.sendRate) { Format.bitRate($0) } } ?? "—"
            let title = n?.counters.title ?? id
            return DeviceSummary(title: title, symbol: n?.counters.kind == .wifi ? "wifi" : "network", value: "↓ \(rx)", subtitle: "↑ \(tx) · \(id)", values: Self.sum(performance.netReceive[id]?.values, performance.netSend[id]?.values), color: PerfColor.netReceive, yMax: nil)
        case .gpu(let id):
            let g = s.gpus.first { $0.id == id }
            let util = g.map { Format.measured($0.utilization) { Format.percent($0, digits: 0) } } ?? "—"
            return DeviceSummary(title: "GPU", symbol: "cube.transparent", value: util, subtitle: g?.name ?? "", values: performance.gpuUtilization[id]?.values ?? [], color: PerfColor.gpu, yMax: 100)
        }
    }

    static func sum(_ a: [Double?]?, _ b: [Double?]?) -> [Double?] {
        let x = a ?? [], y = b ?? []
        let n = max(x.count, y.count)
        return (0..<n).map { i in
            let p = i < x.count ? x[i] : nil
            let q = i < y.count ? y[i] : nil
            if p == nil && q == nil { return nil }
            return (p ?? 0) + (q ?? 0)
        }
    }
}

private extension View {
    /// 图表外面的圆角容器。
    func chartCard() -> some View {
        self
            .padding(12)
            .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

private struct DetailHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.weight(.semibold))
            if !subtitle.isEmpty {
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct CPUDetail: View {
    @ObservedObject var performance: PerformanceStore
    @AppStorage("showLogicalProcessors") private var showCores = false

    var body: some View {
        let s = performance.system
        let info = performance.cpuInfo
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(title: "CPU", subtitle: info.brand)
            HStack {
                Text("% 利用率（整机，全部逻辑处理器合计 = 100%）").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("显示各逻辑处理器", isOn: $showCores).toggleStyle(.checkbox).font(.caption)
            }
            if showCores && !performance.perCore.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                    ForEach(Array(performance.perCore.enumerated()), id: \.offset) { index, series in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CPU \(index)").font(.caption2).foregroundStyle(.secondary)
                            Sparkline(values: series.values, color: PerfColor.cpu, yMax: 100)
                                .frame(height: 54)
                                .overlay(Rectangle().strokeBorder(PerfColor.cpu.opacity(0.3), lineWidth: 0.5))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("逻辑处理器 \(index)")
                        .accessibilityValue(series.latest.flatMap { $0 }.map { Format.percent($0, digits: 0) } ?? "无数据")
                    }
                }
            } else {
                UsageChart(
                    series: [
                        ChartSeries(id: "cpu", name: "总利用率", color: PerfColor.cpu, values: performance.cpu.values),
                        ChartSeries(id: "kernel", name: "内核", color: PerfColor.cpu.opacity(0.5), values: performance.cpuSystem.values),
                    ],
                    interval: performance.interval,
                    yMax: 100,
                    accessibilityTitle: "CPU 利用率，最近 \(PerformanceStore.capacity) 次采样",
                    format: { Format.percent($0, digits: 0) }
                )
                .frame(height: 240)
                .chartCard()
                HStack(spacing: 12) {
                    LegendDot(color: PerfColor.cpu, title: "总利用率")
                    LegendDot(color: PerfColor.cpu.opacity(0.5), title: "其中内核态")
                }
            }

            StatGrid(items: [
                .measured("利用率", s.cpu) { Format.percent($0.busy * 100) },
                .measured("用户 / 内核", s.cpu) { "\(Format.percent($0.user * 100)) / \(Format.percent($0.system * 100))" },
                StatItem(title: "进程", value: "\(performance.processCount)"),
                StatItem(title: "正常运行时间", value: s.bootDate.map { Format.duration(Date().timeIntervalSince($0)) } ?? "读取失败", isUnavailable: s.bootDate == nil),
                StatItem(title: "平均负载（1 / 5 / 15 分钟）", value: s.loadAverage.map { $0.map { Format.fixed($0, 2) }.joined(separator: " / ") } ?? "读取失败", note: "可运行线程数的平均值，不是百分比"),
                StatItem(title: "物理核心 / 逻辑处理器", value: "\(info.physicalCores) / \(info.logicalCores)"),
                StatItem(title: "性能核心 / 能效核心", value: info.performanceCores.map { p in "\(p) / \(info.efficiencyCores ?? 0)" } ?? "不适用", isUnavailable: info.performanceCores == nil),
                .measured("标称频率", info.nominalFrequencyHz, note: info.nominalFrequencyHz.isMeasured ? nil : "Apple 芯片不公开 CPU 频率") { Format.fixed(Double($0) / 1_000_000_000, 2) + " GHz" },
                StatItem(title: "逐进程 CPU", value: "见「进程」页", note: "其他用户的进程由系统 top 工具提供"),
            ], card: true)
        }
    }
}

private struct MemoryDetail: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let m = performance.system.memory
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(title: "内存", subtitle: m.value.map { Format.bytes($0.totalBytes) } ?? "")
            Text("% 已使用（App 内存 + 联动内存 + 已压缩）").font(.caption).foregroundStyle(.secondary)
            UsageChart(
                series: [ChartSeries(id: "mem", name: "已使用", color: PerfColor.memory, values: performance.memory.values)],
                interval: performance.interval,
                yMax: 100,
                accessibilityTitle: "内存使用率",
                format: { Format.percent($0, digits: 0) }
            )
            .frame(height: 200)
            .chartCard()

            if let stats = m.value {
                MemoryComposition(stats: stats)
                    .frame(height: 44)
            }

            StatGrid(items: [
                .measured("已使用", m) { Format.bytes($0.usedBytes) },
                .measured("可用", m, note: "包含可回收的文件缓存") { Format.bytes($0.availableBytes) },
                .measured("App 内存", m) { Format.bytes($0.appBytes) },
                .measured("联动内存", m, note: "被系统锁定、不能压缩或换出") { Format.bytes($0.wiredBytes) },
                .measured("已压缩", m) { Format.bytes($0.compressedBytes) },
                .measured("缓存的文件", m, note: "需要时可以立即回收") { Format.bytes($0.cachedFilesBytes) },
                .measured("空闲", m) { Format.bytes($0.freeBytes) },
                .measured("交换区已使用", m.flatMap { $0.swapUsedBytes }) { Format.bytes($0) },
                .measured("交换区总量", m.flatMap { $0.swapTotalBytes }) { Format.bytes($0) },
                .measured("内存压力", m.flatMap { $0.pressure }) { $0.label },
            ], card: true)
        }
    }
}

private struct MemoryPart: Identifiable {
    var id: String { name }
    let name: String
    let bytes: UInt64
    let color: Color
}

private struct MemoryComposition: View {
    let stats: MemoryStats

    var body: some View {
        let parts: [MemoryPart] = [
            MemoryPart(name: "App 内存", bytes: stats.appBytes, color: .purple),
            MemoryPart(name: "联动", bytes: stats.wiredBytes, color: .red),
            MemoryPart(name: "已压缩", bytes: stats.compressedBytes, color: .orange),
            MemoryPart(name: "缓存的文件", bytes: min(stats.cachedFilesBytes, stats.availableBytes), color: .gray.opacity(0.6)),
        ]
        let total = Double(max(1, stats.totalBytes))
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        Rectangle()
                            .fill(part.color)
                            .frame(width: max(0, geo.size.width * Double(part.bytes) / total))
                    }
                    Rectangle().fill(Color.secondary.opacity(0.12))
                }
            }
            .frame(height: 16)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            HStack(spacing: 12) {
                ForEach(parts) { part in
                    LegendDot(color: part.color, title: "\(part.name) \(Format.bytes(part.bytes))")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("内存构成")
    }
}

private struct DiskDetail: View {
    @ObservedObject var performance: PerformanceStore
    let id: String

    var body: some View {
        let d = performance.system.disks.first { $0.id == id }
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(title: "磁盘（\(id)）", subtitle: d?.counters.name ?? "")
            Text("传输速率（整块磁盘，所有进程合计）").font(.caption).foregroundStyle(.secondary)
            UsageChart(
                series: [
                    ChartSeries(id: "read", name: "读取", color: PerfColor.diskRead, values: performance.diskRead[id]?.values ?? []),
                    ChartSeries(id: "write", name: "写入", color: PerfColor.diskWrite, values: performance.diskWrite[id]?.values ?? []),
                ],
                interval: performance.interval,
                accessibilityTitle: "磁盘传输速率",
                format: { Format.byteRate($0) }
            )
            .frame(height: 220)
            .chartCard()
            HStack(spacing: 12) {
                LegendDot(color: PerfColor.diskRead, title: "读取")
                LegendDot(color: PerfColor.diskWrite, title: "写入")
            }
            if let d {
                StatGrid(items: [
                    .measured("读取速度", d.readRate) { Format.byteRate($0) },
                    .measured("写入速度", d.writeRate) { Format.byteRate($0) },
                    .measured("平均响应时间", d.averageLatency, note: "本采样间隔内每次 I/O 的平均耗时") { Format.latency($0) },
                    .measured("读取 IOPS", d.readOpsRate) { Format.fixed($0, 0) },
                    .measured("写入 IOPS", d.writeOpsRate) { Format.fixed($0, 0) },
                    StatItem(title: "位置", value: d.counters.isInternal.map { $0 ? "内置" : "外置" } ?? "未知", isUnavailable: d.counters.isInternal == nil),
                    StatItem(title: "累计读取", value: Format.bytes(d.counters.bytesRead), note: "自磁盘驱动加载（通常为开机）以来"),
                    StatItem(title: "累计写入", value: Format.bytes(d.counters.bytesWritten), note: "自磁盘驱动加载（通常为开机）以来"),
                    StatItem(title: "活动时间 %", value: "不支持", note: "macOS 没有与 Windows「活动时间」等价的可靠计数", isUnavailable: true),
                ], card: true)
            }
            Divider()
            Text("已挂载的卷").font(.headline)
            Text("APFS 卷共享容器空间，这里列出所有可见卷，不按物理磁盘拆分。").font(.caption).foregroundStyle(.secondary)
            ForEach(performance.volumes) { v in
                VolumeRow(volume: v)
            }
        }
    }
}

private struct VolumeRow: View {
    let volume: VolumeInfo

    var body: some View {
        let fraction = volume.totalBytes > 0 ? Double(volume.usedBytes) / Double(volume.totalBytes) : 0
        HStack(spacing: 10) {
            FileIcon(path: volume.path, size: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(volume.name).font(.callout)
                    if volume.isRoot { Text("启动卷").font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    Text("可用 \(Format.decimalBytes(volume.availableBytes)) / 共 \(Format.decimalBytes(volume.totalBytes))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                ProgressView(value: fraction)
                    .tint(fraction > 0.9 ? .red : .accentColor)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NetworkDetail: View {
    @ObservedObject var performance: PerformanceStore
    let id: String

    var body: some View {
        let n = performance.system.interfaces.first { $0.id == id }
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(title: n?.counters.title ?? id, subtitle: "\(n?.counters.kind.label ?? "") · \(id)")
            Text("吞吐量（整个接口，所有进程合计；逐进程流量见活动监视器的「网络」标签）").font(.caption).foregroundStyle(.secondary)
            UsageChart(
                series: [
                    ChartSeries(id: "rx", name: "接收", color: PerfColor.netReceive, values: performance.netReceive[id]?.values ?? []),
                    ChartSeries(id: "tx", name: "发送", color: PerfColor.netSend, values: performance.netSend[id]?.values ?? []),
                ],
                interval: performance.interval,
                accessibilityTitle: "网络吞吐量",
                format: { Format.bitRate($0) }
            )
            .frame(height: 220)
            .chartCard()
            HStack(spacing: 12) {
                LegendDot(color: PerfColor.netReceive, title: "接收")
                LegendDot(color: PerfColor.netSend, title: "发送")
            }
            if let n {
                let c = n.counters
                StatGrid(items: [
                    .measured("接收", n.receiveRate) { Format.bitRate($0) },
                    .measured("发送", n.sendRate) { Format.bitRate($0) },
                    StatItem(title: "状态", value: c.isUp ? "已启用" : "未启用"),
                    StatItem(title: "累计接收", value: Format.bytes(c.bytesIn), note: "接口计数器，自接口启动以来"),
                    StatItem(title: "累计发送", value: Format.bytes(c.bytesOut), note: "接口计数器，自接口启动以来"),
                    StatItem(title: "链路速度", value: c.linkSpeedBitsPerSecond.map { Format.bitRate(Double($0) / 8) } ?? "未报告", isUnavailable: c.linkSpeedBitsPerSecond == nil),
                    StatItem(title: "IP 地址", value: c.addresses.isEmpty ? "无" : c.addresses.joined(separator: "\n")),
                    StatItem(title: "计入整机合计", value: c.isConfigured && c.kind != .vpn ? "是" : "否", note: "VPN 隧道的流量同时经过物理网卡，不重复计入"),
                ], card: true)
            }
        }
    }
}

private struct GPUDetail: View {
    @ObservedObject var performance: PerformanceStore
    let id: String

    var body: some View {
        let g = performance.system.gpus.first { $0.id == id }
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(title: "GPU", subtitle: g?.name ?? "")
            if let g {
                if g.utilization.isMeasured {
                    Text("% 利用率（驱动报告的整块 GPU 数值）").font(.caption).foregroundStyle(.secondary)
                    UsageChart(
                        series: [ChartSeries(id: "gpu", name: "利用率", color: PerfColor.gpu, values: performance.gpuUtilization[id]?.values ?? [])],
                        interval: performance.interval,
                        yMax: 100,
                        accessibilityTitle: "GPU 利用率",
                        format: { Format.percent($0, digits: 0) }
                    )
                    .frame(height: 220)
                    .chartCard()
                } else {
                    Text("这块 GPU 的驱动没有报告利用率，Runvitra 不做估算。")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .background(Color.secondary.opacity(0.06))
                }
                StatGrid(items: [
                    .measured("利用率", g.utilization) { Format.percent($0) },
                    .measured("渲染器", g.rendererUtilization) { Format.percent($0) },
                    .measured("Tiler", g.tilerUtilization) { Format.percent($0) },
                    .measured("GPU 使用中的内存", g.memoryInUse, note: "驱动报告值") { Format.bytes($0) },
                    g.hasUnifiedMemory == true
                        ? StatItem(title: "专用显存", value: "统一内存架构", note: "与 CPU 共用系统内存，没有独立显存")
                        : .measured("专用显存", g.dedicatedMemoryTotal) { Format.bytes($0) },
                    StatItem(title: "Metal 建议工作集", value: g.recommendedMaxWorkingSet.map { Format.bytes($0) } ?? "未知", note: "Metal 给出的建议上限，不是显存容量"),
                    StatItem(title: "低功耗 / 可移除", value: "\(g.isLowPower == true ? "是" : "否") / \(g.isRemovable == true ? "是" : "否")"),
                    StatItem(title: "逐进程 GPU", value: "不支持", note: "macOS 没有逐进程 GPU 使用率的公开接口", isUnavailable: true),
                ], card: true)
                Text("利用率与内存数值来自 IOAccelerator 的 PerformanceStatistics。它们是驱动报告的实测值，但字段没有公开文档，可能随系统版本变化；缺失时显示「不支持」。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
