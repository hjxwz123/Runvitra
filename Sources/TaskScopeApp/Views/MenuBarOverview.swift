import AppKit
import SwiftUI
import TaskScopeCore

/// 菜单栏（托盘）图标。内容由设置决定：图标、CPU 百分比、CPU + 内存或 CPU 历史小图。
struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let s = performance.system
        let cpu = s.cpu.value.map { Format.percent($0.busy * 100, digits: 0) } ?? "—"
        switch settings.menuBarLabel {
        case .icon:
            Image(nsImage: TrayIcon.image)
                .accessibilityLabel("TaskScope")
        case .cpu:
            HStack(spacing: 3) {
                Image(systemName: "cpu")
                Text(cpu).monospacedDigit()
            }
            .accessibilityLabel("TaskScope，CPU \(cpu)")
        case .cpuAndMemory:
            let mem = s.memory.value.map { Format.percent($0.usedFraction * 100, digits: 0) } ?? "—"
            Text("CPU \(cpu)  内存 \(mem)")
                .monospacedDigit()
                .accessibilityLabel("TaskScope，CPU \(cpu)，内存 \(mem)")
        case .cpuGraph:
            Image(nsImage: MenuBarGraph.image(values: performance.cpu.values))
                .accessibilityLabel("TaskScope，CPU \(cpu)")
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
        image.accessibilityDescription = "TaskScope"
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
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarContent(performance: model.performance, store: model.store, open: { page in
            if let page { model.page = page }
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        })
    }
}

private struct MenuBarContent: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var store: ProcessStore
    let open: (Page?) -> Void

    var body: some View {
        let s = performance.system
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("TaskScope").font(.headline)
                Spacer()
                if settings.updateSpeed == .paused {
                    Label("更新已暂停", systemImage: "pause.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("\(performance.processCount) 个进程")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.bottom, 10)

            VStack(spacing: 8) {
                MeterRow(title: "CPU", value: Format.measured(s.cpu) { Format.percent($0.busy * 100) }, values: performance.cpu.values, color: .blue, yMax: 100)
                MeterRow(title: "内存", value: Format.measured(s.memory) { Format.bytes($0.usedBytes) }, values: performance.memory.values, color: .purple, yMax: 100)
                MeterRow(title: "网络", value: "↓ " + Format.measured(s.totalReceiveRate) { Format.bitRate($0) } + "  ↑ " + Format.measured(s.totalSendRate) { Format.bitRate($0) }, values: performance.netReceiveTotal.values, color: .orange, yMax: nil)
                MeterRow(title: "磁盘", value: "读 " + Format.measured(s.totalDiskReadRate) { Format.byteRate($0) } + "  写 " + Format.measured(s.totalDiskWriteRate) { Format.byteRate($0) }, values: performance.diskReadTotal.values, color: .green, yMax: nil)
                if let battery = s.battery.value {
                    HStack {
                        Text("电池").foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
                        Text("\(Format.percent(battery.chargePercent, digits: 0))，\(battery.stateTitle)")
                        Spacer()
                    }
                    .font(.callout.monospacedDigit())
                }
            }

            Divider().padding(.vertical, 10)

            Text("CPU 占用最高").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
            VStack(spacing: 3) {
                ForEach(topItems, id: \.id) { item in
                    HStack(spacing: 6) {
                        FileIcon(path: item.records.first?.executablePath)
                        Text(item.displayName).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Format.measured(item.cpu.total) { Format.percent(settings.cpuMode.convert(corePercent: $0, logicalCores: store.logicalCores)) })
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
                if topItems.isEmpty {
                    Text("等待首次采样…").font(.callout).foregroundStyle(.secondary)
                }
            }

            Divider().padding(.vertical, 10)

            HStack(spacing: 8) {
                Button("打开 TaskScope") { open(nil) }
                    .keyboardShortcut(.defaultAction)
                Button("活动监视器") { open(.activity) }
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help("设置")
                .accessibilityLabel("设置")
                Button("退出") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
    }

    private var topItems: [ProcessItem] {
        Array(ProcessSort(key: .cpu, ascending: false).flatten(store.sections).prefix(5))
    }
}

private struct MeterRow: View {
    let title: String
    let value: String
    let values: [Double?]
    let color: Color
    let yMax: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
            Text(value).monospacedDigit().lineLimit(1)
            Spacer(minLength: 6)
            Sparkline(values: values, color: color, yMax: yMax)
                .frame(width: 64, height: 18)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
