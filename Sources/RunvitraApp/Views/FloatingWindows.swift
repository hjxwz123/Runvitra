import AppKit
import SwiftUI
import RunvitraCore

// 活动监视器「窗口」菜单中的浮动小窗口：CPU 使用率、CPU 历史记录、GPU 历史记录。

enum FloatingWindowID {
    static let cpuUsage = "cpu-usage"
    static let cpuHistory = "cpu-history"
    static let gpuHistory = "gpu-history"
}

/// 让窗口浮在其他窗口之上（与活动监视器的这几个小窗口一致）。
private struct FloatingWindowModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.background(WindowAccessor { window in
            window.level = .floating
            window.collectionBehavior.insert(.fullScreenAuxiliary)
        })
    }
}

extension View {
    func floatingWindow() -> some View { modifier(FloatingWindowModifier()) }
}

/// 每个逻辑核心一根竖条。
struct CPUUsageWindow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        CPUUsageMeters(performance: model.performance)
            .floatingWindow()
    }
}

private struct CPUUsageMeters: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let cores = performance.system.perCore
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 3) {
                if cores.isEmpty {
                    Text(L("等待首次采样…")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(Array(cores.enumerated()), id: \.offset) { index, core in
                    CoreMeter(user: core.user + core.nice, system: core.system)
                        .accessibilityElement()
                        .accessibilityLabel(L("核心 \(index + 1)"))
                        .accessibilityValue(Format.percent(core.busy * 100, digits: 0))
                }
            }
            HStack(spacing: 12) {
                LegendDot(color: .green, title: L("用户"))
                LegendDot(color: .red, title: L("系统"))
                Spacer()
                Text(Format.measured(performance.system.cpu) { Format.percent($0.busy * 100) })
                    .monospacedDigit()
                    .font(.caption)
            }
        }
        .padding(10)
        .frame(minWidth: 160, idealWidth: max(160, CGFloat(cores.count) * 16 + 20), minHeight: 120, idealHeight: 180)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct CoreMeter: View {
    let user: Double
    let system: Double

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.07))
                VStack(spacing: 0) {
                    Rectangle().fill(Color.green).frame(height: Self.height(h, user))
                    Rectangle().fill(Color.red).frame(height: Self.height(h, system))
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
        .frame(minWidth: 6)
    }

    private static func height(_ total: CGFloat, _ fraction: Double) -> CGFloat {
        guard total.isFinite, total > 0, fraction.isFinite else { return 0 }
        return total * CGFloat(min(1, max(0, fraction)))
    }
}

/// 每个逻辑核心一张历史曲线。
struct CPUHistoryWindow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        CPUHistoryGrid(performance: model.performance)
            .floatingWindow()
    }
}

private struct CPUHistoryGrid: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let cores = performance.perCore
        let columns = Array(repeating: GridItem(.flexible(minimum: 90), spacing: 6), count: cores.count > 8 ? 4 : 2)
        ScrollView {
            if cores.isEmpty {
                Text(L("等待首次采样…")).foregroundStyle(.secondary).padding()
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(cores.enumerated()), id: \.offset) { index, series in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("核心 \(index + 1)")).font(.caption2).foregroundStyle(.secondary)
                        Sparkline(values: series.values, color: .green, yMax: 100, axis: performance.axis)
                            .frame(height: 44)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("核心 \(index + 1)"))
                    .accessibilityValue(series.latest.flatMap { $0 }.map { Format.percent($0, digits: 0) } ?? L("等待采样"))
                }
            }
            .padding(10)
        }
        .frame(minWidth: 240, idealWidth: 360, minHeight: 160, idealHeight: 320)
    }
}

/// 每块 GPU 的利用率历史。
struct GPUHistoryWindow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GPUHistoryList(performance: model.performance)
            .floatingWindow()
    }
}

private struct GPUHistoryList: View {
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let gpus = performance.system.gpus
        VStack(alignment: .leading, spacing: 10) {
            if gpus.isEmpty {
                Text(L("没有检测到 GPU。")).foregroundStyle(.secondary)
            }
            ForEach(gpus, id: \.id) { gpu in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(gpu.name).font(.callout.weight(.medium))
                        Spacer()
                        Text(Format.measured(gpu.utilization) { Format.percent($0, digits: 0) })
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if gpu.utilization.isMeasured {
                        Sparkline(values: performance.gpuUtilization[gpu.id]?.values ?? [], color: .cyan, yMax: 100, axis: performance.axis)
                            .frame(height: 60)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                    } else {
                        Text(gpu.utilization.status.shortLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(minWidth: 260, idealWidth: 320, minHeight: 120, idealHeight: 200)
    }
}
