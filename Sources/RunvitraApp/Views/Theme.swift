import SwiftUI
import RunvitraCore

/// 全应用共用的配色与小组件。
///
/// 每类指标有固定的颜色（侧栏图标、图表、表格里的用量条、菜单栏面板都用同一套），
/// 用系统色以便自动适配浅色 / 深色模式和「增强对比度」。
enum Theme {
    static let cpu = Color.blue
    static let memory = Color.purple
    static let diskRead = Color.green
    static let diskWrite = Color.orange
    static let netReceive = Color.cyan
    static let netSend = Color.pink
    static let gpu = Color.indigo
    static let energy = Color.yellow
    static let ports = Color.teal
    static let history = Color.mint
    static let startup = Color.orange
    static let users = Color.gray
    static let services = Color.brown

    /// 卡片、分组背景：比窗口背景略深（深色模式下略浅），不用模糊材质。
    static let groupFill = Color.primary.opacity(0.045)
    static let hairline = Color.primary.opacity(0.08)
    static let cornerRadius: CGFloat = 10
}

// MARK: - 侧栏图标

/// 系统设置风格的侧栏图标：彩色圆角方块里放白色 SF Symbol。
struct SymbolTile: View {
    let systemImage: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(color.gradient)
            )
            .accessibilityHidden(true)
    }
}

// MARK: - 用量条

/// 细长的胶囊用量条（0...1）。
struct UsageBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(color)
                    .frame(width: max(fraction > 0 ? height : 0, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - 小标签

/// 小号胶囊标签：「来自 top」「已退出」「需要管理员」等。
struct Pill: View {
    let text: String
    var color: Color = .secondary
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
    }
}

extension MetricDisplay {
    /// 数值由系统 top 工具补上时，在悬停提示里注明来源。
    func sourcedFromTop(_ flag: Bool) -> MetricDisplay {
        guard flag, status == .measured else { return self }
        var copy = self
        copy.help += "\n来自系统 top 工具：Runvitra 无权直接读取这个进程，由 top 提供实测值。"
        return copy
    }
}
