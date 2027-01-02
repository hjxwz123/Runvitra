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
            // 放得下就铺满整行；放不下（设备多、窗口窄）就横向滚动。
            ViewThatFits(in: .horizontal) {
                tileRow(devices, selected: selected, fill: true)
                ScrollViewReader { proxy in
                    FadingHScroll {
                        tileRow(devices, selected: selected, fill: false)
                    }
                    .onAppear { proxy.scrollTo(selected.id) }
                    .onChange(of: model.performanceDevice) { _, id in
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
                    }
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
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, Theme.panelInset)
    }
}

extension PerformanceView {
    func tileRow(_ devices: [PerfDevice], selected: PerfDevice, fill: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(devices) { device in
                let info = DeviceSummary.make(device, performance, thermal)
                LiveTile(title: info.title, symbol: info.symbol, color: info.color, value: info.value, detail: info.subtitle,
                         axis: device == .thermal ? thermal.axis : performance.axis, values: info.values, yMax: info.yMax, selected: device.id == selected.id, large: true, fill: fill) {
                    model.performanceDevice = device.id
                }
                .id(device.id)
            }
        }
        .padding(1)
    }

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
                                Sparkline(values: series.values, color: Theme.cpu, yMax: 100, axis: performance.axis)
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
                        axis: performance.axis,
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
                    axis: performance.axis,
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
                    axis: performance.axis,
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
                    axis: performance.axis,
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
                        axis: performance.axis,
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
            if let message = thermal.controlError {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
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
                            axis: thermal.axis,
                            yMax: snap.fans.compactMap(\.maximumRPM).max().map { ($0 / 1000).rounded(.up) * 1000 },
                            accessibilityTitle: L("风扇转速"),
                            format: { "\(Int($0))" }
                        )
                        .frame(height: 190)
                    }
                    FanPresetBar(thermal: thermal, fans: snap.fans)
                    FanHelperCard(thermal: thermal)
                    if thermal.curve != nil {
                        Label(L("曲线调速中。关闭窗口后继续运行，恢复自动后可单独调节和编辑当前预设。"), systemImage: "waveform.path.ecg")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(snap.fans) { fan in
                        FanControlCard(fan: fan, color: color(fan.index), thermal: thermal)
                    }
                    if snap.anyManual || thermal.controls.busy || thermal.curve != nil {
                        Button(L("全部恢复自动")) { thermal.apply(.automatic(fan: nil), model: model) }
                            .buttonStyle(SoftButtonStyle())
                            .disabled(thermal.installing || thermal.isPreview)
                    }
                }
                if let t = snap.temperature {
                    GraphCard(title: L("温度")) {
                        Text(L("\(t.sensorCount) 个传感器")).font(.system(size: 11)).foregroundStyle(.secondary)
                    } content: {
                        UsageChart(
                            series: [ChartSeries(id: "temp", name: L("最高温度"), color: Theme.heat, values: thermal.temperatureHistory.values)],
                            axis: thermal.axis,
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

/// 免密码调节：未开启时每次调节都弹出管理员授权；开启后（授权一次）直接调节。已开启时不占位置。
struct FanHelperCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        if thermal.helperState != .ready {
            HStack(spacing: 10) {
                Image(systemName: thermal.helperState == .notInstalled ? "lock.fill" : "exclamationmark.lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(thermal.helperState == .notInstalled ? Color.secondary : Color.orange)
                Text(title).font(.system(size: 12.5))
                Spacer(minLength: 12)
                Button(thermal.helperState == .notInstalled ? L("开启…") : L("重新安装…")) { thermal.installHelper(model: model) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(thermal.busy || thermal.isPreview)
            }
            .card(padding: 12)
            .accessibilityElement(children: .contain)
        }
    }

    private var title: String {
        switch thermal.helperState {
        case .ready, .notInstalled: return L("免密码调节风扇")
        case .outdated: return L("免密码助手需要更新")
        case .invalid: return L("免密码助手的权限不正确")
        }
    }
}

/// 一个风扇：当前转速、范围条、模式与调节。
private struct FanControlCard: View {
    enum Choice: Hashable { case automatic, fixed, maximum }

    let fan: FanReading
    let color: Color
    @ObservedObject var thermal: ThermalStore
    @EnvironmentObject private var model: AppModel
    @State private var drag: Double?
    @State private var dragging = false
    @State private var editingFixed = false

    private var requested: FanCommand? { thermal.controls.desired(fan.index) }
    private var choice: Choice? {
        if editingFixed { return .fixed }
        switch requested {
        case .maximum: return .maximum
        case .automatic: return .automatic
        case .fixed: return .fixed
        default:
            switch fan.mode {
            case .automatic: return .automatic
            case .unknown: return nil
            case .manual:
                if let t = fan.targetRPM, let hi = fan.maximumRPM, abs(t - floor(hi)) < 1 { return .maximum }
                return .fixed
            }
        }
    }

    private var rpm: Double {
        guard let range = fan.adjustableRange else { return 0 }
        if let drag { return drag }
        if case .fixed(_, let value) = requested { return Double(value) }
        let v = fan.mode == .automatic ? fan.currentRPM : fan.targetRPM ?? fan.currentRPM
        return min(Double(range.upperBound), max(Double(range.lowerBound), (v / 100).rounded() * 100))
    }

    private func setRPM(_ value: Double, delay: Double = 0) {
        editingFixed = false
        thermal.apply(.fixed(fan: fan.index, rpm: Int(value.rounded())), model: model, delay: delay)
    }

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
                SegmentedPills(options: [Optional(Choice.automatic), .fixed, .maximum], selection: Binding(
                    get: { choice }, set: { selection in
                        editingFixed = false
                        switch selection {
                        case .automatic: thermal.apply(.automatic(fan: fan.index), model: model)
                        case .maximum where range != nil: thermal.apply(.maximum(fan: fan.index), model: model)
                        // Choosing Fixed only exposes the slider. Do not send an arbitrary
                        // initial RPM or trigger two password prompts before the first edit.
                        case .fixed where range != nil: editingFixed = true
                        default: break
                        }
                    }), title: { c in
                        switch c {
                        case .automatic: return L("自动")
                        case .fixed: return L("固定")
                        case .maximum: return L("最高")
                        case nil: return L("未知")
                        }
                    })
                if choice == .fixed, let range {
                    HStack(spacing: 8) {
                        Slider(value: Binding(get: { rpm }, set: { value in
                            if dragging { drag = value } else { setRPM(value, delay: 0.35) }
                        }), in: Double(range.lowerBound)...Double(range.upperBound),
                           step: Double(min(100, range.upperBound - range.lowerBound))) { editing in
                            dragging = editing
                            if editing { drag = rpm }
                            else if let value = drag { drag = nil; setRPM(value) }
                        }
                        .frame(width: 165).tint(color)
                        .accessibilityLabel(L("目标转速"))
                        .accessibilityValue(L("\(Int(rpm)) 转每分"))
                        Text("\(Int(rpm))").font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 44, alignment: .trailing)
                    }
                }
                if requested != nil {
                    Text(L("正在应用…")).font(.caption).foregroundStyle(.secondary)
                } else if editingFixed {
                    Text(L("拖动滑块，松开后生效")).font(.caption).foregroundStyle(.secondary)
                } else if range == nil {
                    Text(L("转速范围不可用")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(thermal.helperState == .ready ? L("调整后自动应用") : L("调整后需要管理员授权"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .onChange(of: requested) { _, request in
                if request != nil && !dragging { editingFixed = false }
            }
            .onChange(of: thermal.curve?.id) { _, _ in editingFixed = false; dragging = false; drag = nil }
            .disabled(thermal.installing || thermal.isPreview || thermal.curve != nil)
        }
        .card(padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fan.name)
    }
}
