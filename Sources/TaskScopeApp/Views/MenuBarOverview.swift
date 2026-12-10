import AppKit
import SwiftUI
import TaskScopeCore

/// 菜单栏概览（默认关闭，在设置中开启）。
struct MenuBarOverview: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarContent(performance: model.performance, store: model.store, open: {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        })
    }
}

private struct MenuBarContent: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var store: ProcessStore
    let open: () -> Void

    var body: some View {
        let s = performance.system
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TaskScope").font(.headline)
                Spacer()
                if settings.updateSpeed == .paused {
                    Label("已暂停", systemImage: "pause.circle").font(.caption).foregroundStyle(.orange)
                }
            }
            row("CPU", Format.measured(s.cpu) { Format.percent($0.busy * 100) }, performance.cpu.values, .blue, 100)
            row("内存", Format.measured(s.memory) { "\(Format.bytes($0.usedBytes))（\(Format.percent($0.usedFraction * 100, digits: 0))）" }, performance.memory.values, .purple, 100)
            HStack {
                Text("网络").frame(width: 44, alignment: .leading)
                Text("↓ " + Format.measured(s.totalReceiveRate) { Format.bitRate($0) })
                Text("↑ " + Format.measured(s.totalSendRate) { Format.bitRate($0) })
            }
            .font(.callout.monospacedDigit())
            HStack {
                Text("磁盘").frame(width: 44, alignment: .leading)
                Text("读 " + Format.measured(s.totalDiskReadRate) { Format.byteRate($0) })
                Text("写 " + Format.measured(s.totalDiskWriteRate) { Format.byteRate($0) })
            }
            .font(.callout.monospacedDigit())

            Divider()
            Text("CPU 占用最高").font(.caption).foregroundStyle(.secondary)
            ForEach(topItems, id: \.id) { item in
                HStack {
                    FileIcon(path: item.records.first?.executablePath)
                    Text(item.displayName).lineLimit(1)
                    Spacer()
                    Text(Format.measured(item.cpu.total) { Format.percent(settings.cpuMode.convert(corePercent: $0, logicalCores: store.logicalCores)) })
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
            Divider()
            HStack {
                Button("打开 TaskScope", action: open)
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    private var topItems: [ProcessItem] {
        Array(ProcessSort(key: .cpu, ascending: false).flatten(store.sections).prefix(5))
    }

    private func row(_ title: String, _ value: String, _ values: [Double?], _ color: Color, _ max: Double) -> some View {
        HStack {
            Text(title).frame(width: 44, alignment: .leading)
            Text(value).monospacedDigit()
            Spacer()
            Sparkline(values: values, color: color, yMax: max)
                .frame(width: 70, height: 20)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
