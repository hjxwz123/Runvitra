import AppKit
import SwiftUI
import RunvitraCore

/// 菜单栏（托盘）图标。内容由设置决定：图标、CPU 百分比、CPU + 内存或 CPU 历史小图。
struct MenuBarLabel: View {
    // 不观察 model 和 performance：只显示图标时不随采样重绘，实时样式由 LiveMenuBarLabel 观察。
    let model: AppModel
    @ObservedObject var settings: AppSettings
    let performance: PerformanceStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = RenderCounter.hit("MenuBarLabel")
        label
            .onAppear {
                // 菜单栏图标一直存在：主窗口关闭后，也能从这里重新打开主窗口和设置。
                model.backgroundOpenWindow = { id in openWindow(id: id) }
            }
    }

    @ViewBuilder
    private var label: some View {
        if settings.menuBarLabel == .icon {
            Image(nsImage: TrayIcon.image)
                .accessibilityLabel("Runvitra")
        } else {
            LiveMenuBarLabel(style: settings.menuBarLabel, feed: model.trayFeed, performance: performance)
        }
    }
}

/// 显示实时数据的菜单栏图标样式。
private struct LiveMenuBarLabel: View {
    let style: MenuBarLabelStyle
    @ObservedObject var feed: RefreshFeed
    let performance: PerformanceStore

    var body: some View {
        let _ = RenderCounter.hit("LiveMenuBarLabel")
        let s = performance.system
        let cpu = s.cpu.value.map { Format.percent($0.busy * 100, digits: 0) } ?? "—"
        switch style {
        case .icon:
            Image(nsImage: TrayIcon.image)
                .accessibilityLabel("Runvitra")
        case .cpu:
            HStack(spacing: 3) {
                Image(systemName: "cpu")
                Text(cpu).monospacedDigit()
            }
            .accessibilityLabel(L("Runvitra，CPU \(cpu)"))
        case .cpuAndMemory:
            let mem = s.memory.value.map { Format.percent($0.usedFraction * 100, digits: 0) } ?? "—"
            Text(L("CPU \(cpu)  内存 \(mem)"))
                .monospacedDigit()
                .accessibilityLabel(L("Runvitra，CPU \(cpu)，内存 \(mem)"))
        case .cpuGraph:
            Image(nsImage: MenuBarGraph.image(values: performance.cpu.values))
                .accessibilityLabel(L("Runvitra，CPU \(cpu)"))
        }
    }
}

/// 菜单栏图标：与应用图标同一造型（分成四段的镜圈、镜片里的脉搏线、手柄），
/// 绘制为模板图像，自动适配浅色 / 深色菜单栏。
enum TrayIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let center = NSPoint(x: 7.6, y: 10.4)
            let radius: CGFloat = 5.5
            // 镜圈：四段弧，段间留缝（对应 CPU、内存、磁盘、网络）。
            for (start, end) in [(-36.0, 52.0), (60.0, 128.0), (136.0, 214.0), (222.0, 316.0)] {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: CGFloat(start), endAngle: CGFloat(end))
                arc.lineWidth = 1.7
                arc.stroke()
            }
            // 手柄：从镜圈右下方 45° 伸出。
            let handle = NSBezierPath()
            let d = CGFloat(0.7071)
            handle.move(to: NSPoint(x: center.x + (radius + 1.4) * d, y: center.y - (radius + 1.4) * d))
            handle.line(to: NSPoint(x: 16.4, y: 1.6))
            handle.lineWidth = 2.6
            handle.lineCapStyle = .round
            handle.stroke()
            // 脉搏线。
            let pulse = NSBezierPath()
            let points: [(CGFloat, CGFloat)] = [(-3.7, -0.2), (-1.7, -0.2), (-0.7, 2.7), (0.6, -2.7), (1.6, 0.4), (3.7, 0.4)]
            for (i, p) in points.enumerated() {
                let point = NSPoint(x: center.x + p.0, y: center.y + p.1)
                if i == 0 { pulse.move(to: point) } else { pulse.line(to: point) }
            }
            pulse.lineWidth = 1.25
            pulse.lineJoinStyle = .round
            pulse.lineCapStyle = .round
            pulse.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Runvitra"
        return image
    }()
}

/// 菜单栏小图：绘制为模板图像，自动适配浅色 / 深色菜单栏。
enum MenuBarGraph {
    static func image(values: [Double?]) -> NSImage {
        let size = NSSize(width: 36, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            border.lineWidth = 1
            border.stroke()
            let points = values.suffix(30)
            guard points.count > 1 else { return true }
            let step = (rect.width - 4) / CGFloat(max(1, points.count - 1))
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 2, y: 2))
            for (i, v) in points.enumerated() {
                let y = 2 + (rect.height - 4) * CGFloat(min(100, max(0, v ?? 0)) / 100)
                path.line(to: NSPoint(x: 2 + CGFloat(i) * step, y: y))
            }
            path.line(to: NSPoint(x: 2 + CGFloat(points.count - 1) * step, y: 2))
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 点按菜单栏图标弹出的概览。
struct MenuBarOverview: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        MenuBarContent(feed: model.menuPanelFeed, performance: model.performance, store: model.store, thermal: model.thermal, open: { page in
            if let page { model.page = page }
            model.showMainWindow()
        })
        // 面板窗口的遮挡状态比 onAppear / onDisappear 可靠：据此判断面板是否开着。
        .background(WindowAccessor { model.observeMenuPanel($0) })
    }
}

private struct MenuBarContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    /// 面板只在显示时随采样刷新：面板关上后 SwiftUI 可能仍保留这棵视图，不能让它每次采样都重绘。
    @ObservedObject var feed: RefreshFeed
    let performance: PerformanceStore
    let store: ProcessStore
    let thermal: ThermalStore
    let open: (Page?) -> Void

    var body: some View {
        let _ = RenderCounter.hit("MenuBarContent")
        let s = performance.system
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                BrandMark(size: 18)
                Text("Runvitra").font(.system(size: 13, weight: .semibold))
                Spacer()
                if settings.updateSpeed == .paused {
                    Pill(text: L("已暂停"), color: .orange, systemImage: "pause.fill")
                } else {
                    Text(L("\(performance.processCount) 个进程"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                MiniTile(axis: performance.axis, title: "CPU", value: Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) },
                         values: performance.cpu.values, color: Theme.cpu, yMax: 100) { open(.performance) }
                MiniTile(axis: performance.axis, title: L("内存"), value: Format.measured(s.memory) { Format.bytes($0.usedBytes) },
                         values: performance.memory.values, color: Theme.memory, yMax: 100) { open(.performance) }
                MiniTile(axis: performance.axis, title: L("网络"), value: "↓" + Format.measured(s.totalReceiveRate) { Format.bitRate($0) },
                         values: performance.netReceiveTotal.values, color: Theme.netReceive, yMax: nil) { open(.performance) }
                MiniTile(axis: performance.axis, title: L("磁盘"), value: Format.measured(s.totalDiskReadRate) { Format.byteRate($0) },
                         values: performance.diskReadTotal.values, color: Theme.diskRead, yMax: nil) { open(.performance) }
            }

            if let fan = thermal.snapshot?.fans.first {
                HStack(spacing: 6) {
                    Image(systemName: "fanblades").foregroundStyle(Theme.fan)
                    Text(L("\(Int(fan.currentRPM.rounded())) 转/分")).monospacedDigit()
                    if fan.mode == .manual { Pill(text: L("手动"), color: Theme.fan) }
                    Spacer()
                    if let t = thermal.snapshot?.temperature {
                        Text(Format.fixed(t.maximum, 0) + " °C").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12))
            }
            if let battery = s.battery.value {
                HStack(spacing: 7) {
                    BatteryGlyph(battery: battery, height: 11)
                    Text("\(Format.percent(battery.chargePercent, digits: 0)) · \(battery.stateTitle)").monospacedDigit()
                    Spacer()
                    if let power = battery.power, abs(power) >= 0.1 {
                        Text(Format.signedWatts(power)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(L("CPU 占用最高")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.tertiary)
                    .padding(.bottom, 3)
                ForEach(topItems, id: \.id) { item in
                    HStack(spacing: 7) {
                        FileIcon(path: item.records.first?.executablePath)
                        Text(item.displayName).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Format.measured(item.cpu.total) { Format.percent(settings.cpuMode.convert(corePercent: $0, logicalCores: store.logicalCores)) })
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12))
                    .frame(height: 20)
                    .accessibilityElement(children: .combine)
                }
                if topItems.isEmpty {
                    Text(L("正在采样…")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)

            HStack(spacing: 6) {
                Button(L("打开 Runvitra")) { open(nil) }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                Spacer()
                Button {
                    model.openSettingsPage()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(IconButtonStyle())
                .help(L("设置"))
                .accessibilityLabel(L("设置"))
                Button(L("退出")) { NSApp.terminate(nil) }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private var topItems: [ProcessItem] {
        Array(ProcessSort(key: .cpu, ascending: false).flatten(store.sections).prefix(5))
    }
}

private struct MiniTile: View {
    let axis: SampleTimeline.Axis
    let title: String
    let value: String
    let values: [Double?]
    let color: Color
    let yMax: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                }
                Text(value).font(.system(size: 13, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                Sparkline(values: values, color: color, yMax: yMax, axis: axis).frame(height: 18)
            }
            .padding(8)
            .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
