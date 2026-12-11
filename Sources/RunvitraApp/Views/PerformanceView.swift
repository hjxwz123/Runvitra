import SwiftUI
import RunvitraCore
import RunvitraMac

/// 性能页：顶部一排设备磁贴（CPU、内存、磁盘、网络、GPU、风扇、内容缓存），下面是所选设备的图表和数据。
struct PerformanceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        let _ = RenderCounter.hit("PerformanceView")
        let devices = orderedDevices
        let selected = devices.first { $0.id == model.performanceDevice } ?? .cpu
        VStack(spacing: 12) {
            ScrollViewReader { proxy in
                FadingHScroll {
                    HStack(spacing: 8) {
                        ForEach(devices) { device in
                            let info = DeviceSummary.make(device, performance, thermal)
                            LiveTile(title: info.title, symbol: info.symbol, color: info.color, value: info.value, detail: info.subtitle,
                                     values: info.values, yMax: info.yMax, selected: device.id == selected.id, large: true) {
                                model.performanceDevice = device.id
                            }
                            .id(device.id)
                        }
                    }
                    .padding(1)
                }
                .onAppear { proxy.scrollTo(selected.id) }
                .onChange(of: model.performanceDevice) { _, id in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("设备"))
            ScrollView {
                Group {
                    switch selected {
                    case .cpu: CPUDetail(performance: performance)
                    case .memory: MemoryDetail(performance: performance)
                    case .disk(let id): DiskDetail(performance: performance, id: id)
                    case .network(let id): NetworkDetail(performance: performance, id: id)
                    case .gpu(let id): GPUDetail(performance: performance, id: id)
                    case .thermal: ThermalDetail(thermal: thermal)
                    case .cache: ContentCachePanel().frame(minHeight: 360).card()
                    }
                }
                .frame(maxWidth: 1180, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, Theme.pagePadding)
    }
}

extension PerformanceView {
    /// CPU、内存、GPU、风扇在前，然后是磁盘、网络接口和内容缓存。
    var orderedDevices: [PerfDevice] {
        let all = performance.devices
        func pick(_ match: (PerfDevice) -> Bool) -> [PerfDevice] { all.filter(match) }
        let gpus = pick { if case .gpu = $0 { return true } else { return false } }
        let disks = pick { if case .disk = $0 { return true } else { return false } }
        let nets = pick { if case .network = $0 { return true } else { return false } }
        return [.cpu, .memory] + gpus + (thermal.showsTile ? [.thermal] : []) + disks + nets + [.cache]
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
    static func make(_ device: PerfDevice, _ performance: PerformanceStore, _ thermal: ThermalStore) -> DeviceSummary {
        let s = performance.system
        switch device {
        case .cpu:
            let value = Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) }
            let detail = Format.measured(s.cpu) { L("用户 \(Format.percent($0.user * 100, digits: 0)) · 系统 \(Format.percent($0.system * 100, digits: 0))") }
            return DeviceSummary(title: "CPU", symbol: "cpu", value: value, subtitle: detail, values: performance.cpu.values, color: Theme.cpu, yMax: 100)
        case .memory:
            let value = Format.measured(s.memory) { Format.percent($0.usedFraction * 100, digits: 0) }
            let detail = Format.measured(s.memory) { "\(Format.bytes($0.usedBytes)) / \(Format.bytes($0.totalBytes))" }
            return DeviceSummary(title: L("内存"), symbol: "memorychip", value: value, subtitle: detail, values: performance.memory.values, color: Theme.memory, yMax: 100)
        case .disk(let id):
            let d = s.disks.first { $0.id == id }
            let read = d.map { Format.measured($0.readRate) { Format.byteRate($0) } } ?? "—"
            let write = d.map { Format.measured($0.writeRate) { Format.byteRate($0) } } ?? "—"
            return DeviceSummary(title: L("磁盘 \(id)"), symbol: "internaldrive", value: L("读 \(read)"), subtitle: L("写 \(write)"),
                                 values: PerformanceStore.sum(performance.diskRead[id]?.values, performance.diskWrite[id]?.values), color: Theme.diskRead, yMax: nil)
        case .network(let id):
            let n = s.interfaces.first { $0.id == id }
            let rx = n.map { Format.measured($0.receiveRate) { Format.bitRate($0) } } ?? "—"
            let tx = n.map { Format.measured($0.sendRate) { Format.bitRate($0) } } ?? "—"
            return DeviceSummary(title: n?.counters.title ?? id, symbol: n?.counters.kind == .wifi ? "wifi" : "network", value: "↓ \(rx)", subtitle: "↑ \(tx)",
                                 values: PerformanceStore.sum(performance.netReceive[id]?.values, performance.netSend[id]?.values), color: Theme.netReceive, yMax: nil)
        case .gpu(let id):
            let g = s.gpus.first { $0.id == id }
            let util = g.map { Format.measured($0.utilization) { Format.percent($0, digits: 0) } } ?? "—"
            return DeviceSummary(title: "GPU", symbol: "cube.transparent", value: util, subtitle: g?.name ?? "", values: performance.gpuUtilization[id]?.values ?? [], color: Theme.gpu, yMax: 100)
        case .thermal:
            let snap = thermal.snapshot
            let fan = snap?.fans.first
            let temp = snap?.temperature.map { Format.fixed($0.maximum, 0) + " °C" }
            if let fan {
                return DeviceSummary(title: L("风扇"), symbol: "fanblades", value: L("\(Int(fan.currentRPM.rounded())) 转/分"),
                                     subtitle: temp.map { L("最高 \($0)") } ?? (fan.mode == .manual ? L("手动") : L("自动")),
                                     values: thermal.fanHistory[fan.index]?.values ?? [], color: Theme.fan, yMax: fan.maximumRPM)
            }
            return DeviceSummary(title: L("温度"), symbol: "thermometer.medium", value: temp ?? "—", subtitle: L("无风扇"),
                                 values: thermal.temperatureHistory.values, color: Theme.heat, yMax: nil)
        case .cache:
            return DeviceSummary(title: L("内容缓存"), symbol: "externaldrive.connected.to.line.below", value: L("查看"), subtitle: "AssetCache",
                                 values: [], color: Theme.services, yMax: nil)
        }
    }
}

/// 图表卡片：标题行（可带图例或开关）+ 图表。
private struct GraphCard<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SectionLabel(title)
                Spacer()
                accessory
            }
            content
        }
        .card(padding: 14)
    }
}

private struct DetailTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
        }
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
            GraphCard(title: L("利用率")) {
                if !showCores {
                    LegendDot(color: Theme.cpu, title: L("总计"))
                    LegendDot(color: Theme.netSend, title: L("内核"))
                }
                SegmentedPills(options: [false, true], selection: $showCores, title: { $0 ? L("各核心") : L("整体") })
            } content: {
                if showCores && !performance.perCore.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        ForEach(Array(performance.perCore.enumerated()), id: \.offset) { index, series in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("CPU \(index)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(series.latest.flatMap { $0 }.map { Format.percent($0, digits: 0) } ?? "—")
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                }
                                Sparkline(values: series.values, color: Theme.cpu, yMax: 100)
                                    .frame(height: 46)
                                    .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: 5))
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L("逻辑处理器 \(index)"))
                            .accessibilityValue(series.latest.flatMap { $0 }.map { Format.percent($0, digits: 0) } ?? L("无数据"))
                        }
                    }
                } else {
                    UsageChart(
                        series: [
                            ChartSeries(id: "cpu", name: L("总利用率"), color: Theme.cpu, values: performance.cpu.values),
                            ChartSeries(id: "kernel", name: L("内核"), color: Theme.netSend, values: performance.cpuSystem.values),
                        ],
                        interval: performance.interval,
                        yMax: 100,
                        accessibilityTitle: L("CPU 利用率"),
                        format: { Format.percent($0, digits: 0) }
                    )
                    .frame(height: 230)
                }
            }

            StatGrid(items: [
                .measured(L("利用率"), s.cpu) { Format.percent($0.busy * 100) },
                .measured(L("用户 / 内核"), s.cpu) { "\(Format.percent($0.user * 100)) / \(Format.percent($0.system * 100))" },
                StatItem(title: L("进程"), value: "\(performance.processCount)"),
                StatItem(title: L("线程"), value: performance.threadTotal.total.value.map { String($0) } ?? "—"),
                StatItem(title: L("已运行"), value: s.bootDate.map { Format.duration(Date().timeIntervalSince($0)) } ?? "—", isUnavailable: s.bootDate == nil),
                StatItem(title: L("平均负载"), value: s.loadAverage.map { $0.map { Format.fixed($0, 2) }.joined(separator: " / ") } ?? "—"),
                StatItem(title: L("核心 / 逻辑处理器"), value: "\(info.physicalCores) / \(info.logicalCores)"),
                StatItem(title: L("性能 / 能效核心"), value: info.performanceCores.map { p in "\(p) / \(info.efficiencyCores ?? 0)" } ?? "—", isUnavailable: info.performanceCores == nil),
                .measured(L("标称频率"), info.nominalFrequencyHz) { Format.fixed(Double($0) / 1_000_000_000, 2) + " GHz" },
            ], columns: 3, card: true)
        }
    }
}

private struct MemoryDetail: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let m = performance.system.memory
        VStack(alignment: .leading, spacing: 12) {
            GraphCard(title: L("已使用")) {
                Text(m.value.map { Format.bytes($0.totalBytes) } ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
            } content: {
                UsageChart(
                    series: [ChartSeries(id: "mem", name: L("已使用"), color: Theme.memory, values: performance.memory.values)],
                    interval: performance.interval,
                    yMax: 100,
                    accessibilityTitle: L("内存使用率"),
                    format: { Format.percent($0, digits: 0) }
                )
                .frame(height: 200)
                if let stats = m.value {
                    MemoryComposition(stats: stats)
                }
            }
            StatGrid(items: [
                .measured(L("已使用"), m) { Format.bytes($0.usedBytes) },
                .measured(L("可用"), m) { Format.bytes($0.availableBytes) },
                .measured(L("App 内存"), m) { Format.bytes($0.appBytes) },
                .measured(L("联动内存"), m) { Format.bytes($0.wiredBytes) },
                .measured(L("已压缩"), m) { Format.bytes($0.compressedBytes) },
                .measured(L("缓存的文件"), m) { Format.bytes($0.cachedFilesBytes) },
                .measured(L("空闲"), m) { Format.bytes($0.freeBytes) },
                .measured(L("交换区"), m.flatMap { $0.swapUsedBytes }) { Format.bytes($0) },
                .measured(L("内存压力"), m.flatMap { $0.pressure }) { $0.label },
            ], columns: 3, card: true)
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
            MemoryPart(name: "App", bytes: stats.appBytes, color: Theme.memory),
            MemoryPart(name: L("联动"), bytes: stats.wiredBytes, color: Theme.netSend),
            MemoryPart(name: L("已压缩"), bytes: stats.compressedBytes, color: Theme.diskWrite),
            MemoryPart(name: L("缓存的文件"), bytes: min(stats.cachedFilesBytes, stats.availableBytes), color: .gray.opacity(0.55)),
        ]
        let total = Double(max(1, stats.totalBytes))
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(part.color)
                            .frame(width: max(0, geo.size.width * Double(part.bytes) / total - 2))
                    }
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.07))
                }
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                ForEach(parts) { part in
                    LegendDot(color: part.color, title: "\(part.name) \(Format.bytes(part.bytes))")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("内存构成"))
    }
}

private struct DiskDetail: View {
    @ObservedObject var performance: PerformanceStore
    let id: String

    var body: some View {
        let d = performance.system.disks.first { $0.id == id }
        VStack(alignment: .leading, spacing: 12) {
            GraphCard(title: L("传输速率")) {
                LegendDot(color: Theme.diskRead, title: L("读取"))
                LegendDot(color: Theme.diskWrite, title: L("写入"))
            } content: {
                UsageChart(
                    series: [
                        ChartSeries(id: "read", name: L("读取"), color: Theme.diskRead, values: performance.diskRead[id]?.values ?? []),
                        ChartSeries(id: "write", name: L("写入"), color: Theme.diskWrite, values: performance.diskWrite[id]?.values ?? []),
                    ],
                    interval: performance.interval,
                    accessibilityTitle: L("磁盘传输速率"),
                    format: { Format.byteRate($0) }
                )
                .frame(height: 210)
            }
            if let d {
                StatGrid(items: [
                    .measured(L("读取"), d.readRate) { Format.byteRate($0) },
                    .measured(L("写入"), d.writeRate) { Format.byteRate($0) },
                    .measured(L("平均响应时间"), d.averageLatency) { Format.latency($0) },
                    .measured(L("读取 IOPS"), d.readOpsRate) { Format.fixed($0, 0) },
                    .measured(L("写入 IOPS"), d.writeOpsRate) { Format.fixed($0, 0) },
                    StatItem(title: L("位置"), value: d.counters.isInternal.map { $0 ? L("内置") : L("外置") } ?? "—", isUnavailable: d.counters.isInternal == nil),
                    StatItem(title: L("累计读取"), value: Format.bytes(d.counters.bytesRead)),
                    StatItem(title: L("累计写入"), value: Format.bytes(d.counters.bytesWritten)),
                    StatItem(title: L("设备"), value: d.counters.name),
                ], columns: 3, card: true)
            }
            if !performance.volumes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(L("卷"))
                    ForEach(performance.volumes) { v in VolumeRow(volume: v) }
                }
                .card(padding: 14)
            }
        }
    }
}

private struct VolumeRow: View {
    let volume: VolumeInfo

    var body: some View {
        let fraction = volume.totalBytes > 0 ? Double(volume.usedBytes) / Double(volume.totalBytes) : 0
        HStack(spacing: 10) {
            FileIcon(path: volume.path, size: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(volume.name).font(.system(size: 12.5))
                    if volume.isRoot { Pill(text: L("启动卷")) }
                    Spacer()
                    Text(L("可用 \(Format.decimalBytes(volume.availableBytes)) / \(Format.decimalBytes(volume.totalBytes))"))
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
                UsageBar(fraction: fraction, color: fraction > 0.9 ? .red : Theme.diskRead, height: 5)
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
            GraphCard(title: L("吞吐量")) {
                LegendDot(color: Theme.netReceive, title: L("接收"))
                LegendDot(color: Theme.netSend, title: L("发送"))
            } content: {
                UsageChart(
                    series: [
                        ChartSeries(id: "rx", name: L("接收"), color: Theme.netReceive, values: performance.netReceive[id]?.values ?? []),
                        ChartSeries(id: "tx", name: L("发送"), color: Theme.netSend, values: performance.netSend[id]?.values ?? []),
                    ],
                    interval: performance.interval,
                    accessibilityTitle: L("网络吞吐量"),
                    format: { Format.bitRate($0) }
                )
                .frame(height: 210)
            }
            if let n {
                let c = n.counters
                StatGrid(items: [
                    .measured(L("接收"), n.receiveRate) { Format.bitRate($0) },
                    .measured(L("发送"), n.sendRate) { Format.bitRate($0) },
                    StatItem(title: L("状态"), value: c.isUp ? L("已启用") : L("未启用")),
                    StatItem(title: L("累计接收"), value: Format.bytes(c.bytesIn)),
                    StatItem(title: L("累计发送"), value: Format.bytes(c.bytesOut)),
                    StatItem(title: L("链路速度"), value: c.linkSpeedBitsPerSecond.map { Format.bitRate(Double($0) / 8) } ?? "—", isUnavailable: c.linkSpeedBitsPerSecond == nil),
                    StatItem(title: L("类型"), value: "\(c.kind.label) · \(id)"),
                    StatItem(title: L("IP 地址"), value: c.addresses.isEmpty ? "—" : c.addresses.joined(separator: "\n")),
                ], columns: 3, card: true)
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
            if let g {
                GraphCard(title: L("利用率")) {
                    Text(g.name).font(.system(size: 11)).foregroundStyle(.secondary)
                } content: {
                    UsageChart(
                        series: [ChartSeries(id: "gpu", name: L("利用率"), color: Theme.gpu, values: performance.gpuUtilization[id]?.values ?? [])],
                        interval: performance.interval,
                        yMax: 100,
                        accessibilityTitle: L("GPU 利用率"),
                        format: { Format.percent($0, digits: 0) }
                    )
                    .frame(height: 210)
                    .overlay {
                        if !g.utilization.isMeasured {
                            Text(L("驱动没有报告利用率")).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
                StatGrid(items: [
                    .measured(L("利用率"), g.utilization) { Format.percent($0) },
                    .measured(L("渲染器"), g.rendererUtilization) { Format.percent($0) },
                    .measured(L("拼贴器"), g.tilerUtilization) { Format.percent($0) },
                    .measured(L("使用中的内存"), g.memoryInUse) { Format.bytes($0) },
                    g.hasUnifiedMemory == true
                        ? StatItem(title: L("显存"), value: L("统一内存"))
                        : .measured(L("显存"), g.dedicatedMemoryTotal) { Format.bytes($0) },
                    StatItem(title: L("Metal 建议工作集"), value: g.recommendedMaxWorkingSet.map { Format.bytes($0) } ?? "—"),
                ], columns: 3, card: true)
            }
        }
    }
}

// MARK: - 风扇与温度

private struct ThermalDetail: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snap = thermal.snapshot, snap.available {
                if snap.hasFans {
                    GraphCard(title: L("转速")) {
                        if thermal.isPreview { Pill(text: L("预览数据"), color: .orange) }
                        ForEach(snap.fans) { fan in LegendDot(color: color(fan.index), title: fan.name) }
                    } content: {
                        UsageChart(
                            series: snap.fans.map { fan in
                                ChartSeries(id: "fan\(fan.index)", name: fan.name, color: color(fan.index), values: thermal.fanHistory[fan.index]?.values ?? [])
                            },
                            interval: 2,
                            yMax: snap.fans.compactMap(\.maximumRPM).max().map { ($0 / 1000).rounded(.up) * 1000 },
                            accessibilityTitle: L("风扇转速"),
                            format: { "\(Int($0))" }
                        )
                        .frame(height: 190)
                    }
                    FanHelperCard(thermal: thermal)
                    ForEach(snap.fans) { fan in
                        FanControlCard(fan: fan, color: color(fan.index), busy: thermal.busy,
                                       passwordless: thermal.helperState == .ready) { command in
                            thermal.apply(command, model: model)
                        }
                    }
                    if snap.anyManual {
                        Button(L("全部恢复自动")) { thermal.apply(.automatic(fan: nil), model: model) }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(thermal.busy)
                    }
                }
                if let t = snap.temperature {
                    GraphCard(title: L("温度")) {
                        Text(L("\(t.sensorCount) 个传感器")).font(.system(size: 11)).foregroundStyle(.secondary)
                    } content: {
                        UsageChart(
                            series: [ChartSeries(id: "temp", name: L("最高温度"), color: Theme.heat, values: thermal.temperatureHistory.values)],
                            interval: 2,
                            yMax: 100,
                            accessibilityTitle: L("最高温度"),
                            format: { "\(Int($0))°" }
                        )
                        .frame(height: 150)
                        HStack(spacing: 24) {
                            stat(L("最高"), Format.fixed(t.maximum, 1) + " °C")
                            stat(L("平均"), Format.fixed(t.average, 1) + " °C")
                        }
                    }
                }
            } else if thermal.snapshot == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Text(L("读不到风扇和温度")).font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200).card()
            }
        }
    }

    private func color(_ index: Int) -> Color { index == 0 ? Theme.fan : Theme.netReceive }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .medium).monospacedDigit())
        }
    }
}

/// 免密码调节：未开启时每次调节都弹出管理员授权；开启后（授权一次）直接调节。
struct FanHelperCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            switch thermal.helperState {
            case .ready:
                Button(L("移除…")) { thermal.removeHelper(model: model) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(thermal.busy)
            case .notInstalled:
                Button(L("开启…")) { thermal.installHelper(model: model) }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .disabled(thermal.busy || thermal.isPreview)
            case .outdated, .invalid:
                Button(L("重新安装…")) { thermal.installHelper(model: model) }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .disabled(thermal.busy || thermal.isPreview)
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .contain)
    }

    private var icon: String {
        switch thermal.helperState {
        case .ready: return "lock.open.fill"
        case .notInstalled: return "lock.fill"
        case .outdated, .invalid: return "exclamationmark.lock.fill"
        }
    }

    private var tint: Color {
        switch thermal.helperState {
        case .ready: return Theme.diskRead
        case .notInstalled: return Theme.users
        case .outdated, .invalid: return .orange
        }
    }

    private var title: String {
        switch thermal.helperState {
        case .ready: return L("已开启免密码调节")
        case .notInstalled: return L("每次调节都需要管理员密码")
        case .outdated: return L("免密码助手需要更新")
        case .invalid: return L("免密码助手的权限不正确")
        }
    }

    private var detail: String {
        switch thermal.helperState {
        case .ready:
            return L("助手位于 /Library/PrivilegedHelperTools，只接受风扇命令，只有管理员账户可以使用。")
        case .notInstalled:
            return L("macOS 只允许 root 调节风扇。开启后授权一次，安装一个只接受风扇命令的助手，之后不再询问密码。")
        case .outdated:
            return L("Runvitra 更新后助手也需要更新，授权一次即可。更新前仍会每次询问密码。")
        case .invalid:
            return L("已安装的助手不是 root 所有，或可以被其他用户修改，Runvitra 不会使用它。")
        }
    }
}

/// 一个风扇：当前转速、范围条、模式与调节。
private struct FanControlCard: View {
    enum Choice: Hashable { case automatic, fixed, maximum }

    let fan: FanReading
    let color: Color
    let busy: Bool
    var passwordless = false
    let apply: (FanCommand) -> Void

    @State private var choice: Choice = .automatic
    @State private var rpm: Double = 2000
    @State private var loadedIndex: Int?

    var body: some View {
        let range = fan.adjustableRange
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "fanblades.fill").foregroundStyle(color)
                    Text(fan.name).font(.system(size: 12.5, weight: .semibold))
                    Pill(text: fan.mode == .manual ? L("手动") : (fan.mode == .automatic ? L("自动") : L("未知")),
                         color: fan.mode == .manual ? Theme.fan : .secondary)
                }
                Text("\(Int(fan.currentRPM.rounded()))")
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    + Text(L(" 转/分")).font(.system(size: 11)).foregroundStyle(.secondary)
                if let lo = fan.minimumRPM, let hi = fan.maximumRPM {
                    VStack(alignment: .leading, spacing: 3) {
                        UsageBar(fraction: fan.fraction ?? 0, color: color, height: 5)
                        HStack {
                            Text("\(Int(lo))")
                            Spacer()
                            if let t = fan.targetRPM { Text(L("目标 \(Int(t.rounded()))")) }
                            Spacer()
                            Text("\(Int(hi))")
                        }
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .frame(width: 220)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                SegmentedPills(options: [Choice.automatic, .fixed, .maximum], selection: $choice, title: { c in
                    switch c {
                    case .automatic: return L("自动")
                    case .fixed: return L("固定")
                    case .maximum: return L("最高")
                    }
                })
                if choice == .fixed, let range {
                    HStack(spacing: 8) {
                        Slider(value: $rpm, in: Double(range.lowerBound)...Double(range.upperBound))
                            .frame(width: 180)
                            .tint(color)
                            .accessibilityLabel(L("目标转速"))
                            .accessibilityValue(L("\(roundedRPM) 转每分"))
                        Text("\(roundedRPM)").font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 44, alignment: .trailing)
                    }
                }
                Button {
                    switch choice {
                    case .automatic: apply(.automatic(fan: fan.index))
                    case .fixed: apply(.fixed(fan: fan.index, rpm: roundedRPM))
                    case .maximum: apply(.maximum(fan: fan.index))
                    }
                } label: {
                    if passwordless {
                        Text(busy ? L("正在应用…") : L("应用@@按钮"))
                    } else {
                        Label(busy ? L("正在应用…") : L("应用@@按钮"), systemImage: "lock.fill")
                    }
                }
                .buttonStyle(SoftButtonStyle(prominent: true))
                .disabled(busy || (choice != .automatic && range == nil))
                .help(passwordless ? L("已开启免密码调节") : L("需要管理员密码"))
            }
        }
        .card(padding: 14)
        .onAppear(perform: load)
        .onChange(of: fan.index) { _, _ in load() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fan.name)
    }

    private var roundedRPM: Int { Int((rpm / 100).rounded()) * 100 }

    private func load() {
        guard loadedIndex != fan.index else { return }
        loadedIndex = fan.index
        choice = fan.mode == .manual ? .fixed : .automatic
        let start = fan.targetRPM ?? fan.currentRPM
        if let range = fan.adjustableRange {
            rpm = min(Double(range.upperBound), max(Double(range.lowerBound), (start / 100).rounded() * 100))
        }
    }
}
