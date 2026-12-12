import AppKit
import SwiftUI
import RunvitraCore

/// Runvitra 自己的视觉语言：安静的石墨 / 纸色底，细描边卡片，每类指标一种固定颜色。
/// 不照搬 Windows 或 macOS 自带应用；控件大多自绘，系统字体，浅色 / 深色自动切换。
enum Theme {
    // MARK: 指标颜色（侧栏、透镜、图表、数据条、菜单栏面板共用）
    static let cpu = Color(red: 0.24, green: 0.52, blue: 0.98)
    static let memory = Color(red: 0.66, green: 0.38, blue: 0.96)
    static let energy = Color(red: 0.93, green: 0.70, blue: 0.13)
    static let diskRead = Color(red: 0.16, green: 0.74, blue: 0.47)
    static let diskWrite = Color(red: 0.96, green: 0.58, blue: 0.16)
    static let netReceive = Color(red: 0.07, green: 0.71, blue: 0.83)
    static let netSend = Color(red: 0.93, green: 0.30, blue: 0.56)
    static let gpu = Color(red: 0.40, green: 0.42, blue: 0.95)
    static let fan = Color(red: 0.08, green: 0.69, blue: 0.62)
    static let heat = Color(red: 0.97, green: 0.45, blue: 0.20)
    static let ports = Color(red: 0.08, green: 0.62, blue: 0.62)
    static let history = Color(red: 0.20, green: 0.70, blue: 0.70)
    static let startup = Color(red: 0.96, green: 0.58, blue: 0.16)
    static let services = Color(red: 0.62, green: 0.48, blue: 0.36)
    static let users = Color(red: 0.50, green: 0.55, blue: 0.62)
    /// 强调色（选中、主要按钮），在设置 › 外观里选择；每次绘制时读取当前选择。
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        AccentChoice.current.nsColor(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    })

    // MARK: 表面
    static let canvas = dynamic(light: (0.957, 0.961, 0.973), dark: (0.067, 0.071, 0.082))
    static let sidebar = dynamic(light: (0.925, 0.929, 0.945), dark: (0.090, 0.094, 0.110))
    static let surface = Color(nsColor: surfaceNSColor)
    static let surfaceNSColor = dynamicNS(light: (1, 1, 1), dark: (0.106, 0.110, 0.129))
    /// 没有 Liquid Glass 的系统上，浮层面板的底色。
    static let glassFallback = dynamic(light: (0.985, 0.987, 0.992), dark: (0.125, 0.129, 0.149))
    /// 玻璃下面的淡底色：让面板在纯色背景上也有轮廓。
    static let glassTint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.045) : NSColor(white: 1, alpha: 0.6)
    })
    /// 玻璃面板和胶囊的细描边。
    static let glassEdge = Color.primary.opacity(0.08)
    static let raised = dynamic(light: (0.965, 0.969, 0.980), dark: (0.141, 0.145, 0.169))
    static let hairline = Color.primary.opacity(0.075)
    static let groupFill = Color.primary.opacity(0.04)
    static let hover = Color.primary.opacity(0.055)

    static let cornerRadius: CGFloat = 12
    static let pagePadding: CGFloat = 14
    /// 侧栏浮层离窗口边缘的距离。
    static let panelInset: CGFloat = 10

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: dynamicNS(light: light, dark: dark))
    }

    private static func dynamicNS(light: (Double, Double, Double), dark: (Double, Double, Double)) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
}

// MARK: - 玻璃

/// macOS 26 起用系统的 Liquid Glass；更早的系统用半透明底色 + 细描边代替。
/// 只用在浮在内容之上的一层（侧栏、页眉控件），内容本身（表格、图表）保持不透明，便于阅读。
/// 玻璃画在内容背后：内容不受玻璃的「鲜明度」处理影响（否则图标和次要文字会忽浓忽淡）；
/// 玻璃下面垫一层很淡的底色、外面一圈细描边，背景是纯色时面板也看得清。
/// 玻璃用 AppKit 的 NSGlassEffectView，并让它不接收鼠标事件：SwiftUI 的 glassEffect 放在背景里时，
/// 它的玻璃视图会接住点按，上面的按钮和侧栏项就点不动了。
extension View {
    /// 浮层面板（侧栏）。
    func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background { GlassLayer(shape: shape, cornerRadius: cornerRadius) }
            .overlay(shape.strokeBorder(Theme.glassEdge, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(LiquidGlass.isAvailable ? 0 : 0.06), radius: 8, y: 2)
    }

    /// 胶囊控件（搜索框、页眉按钮组），高度固定为 `height`。
    func glassCapsule(height: CGFloat = 32) -> some View {
        self
            .background { GlassLayer(shape: Capsule(), cornerRadius: height / 2) }
            .overlay(Capsule().strokeBorder(Theme.glassEdge, lineWidth: 1).allowsHitTesting(false))
    }
}

/// 玻璃底：一层淡底色，macOS 26 上再叠系统的 Liquid Glass。
private struct GlassLayer<S: Shape>: View {
    let shape: S
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            shape.fill(LiquidGlass.isAvailable ? Theme.glassTint : Theme.glassFallback)
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                GlassBackdrop(cornerRadius: cornerRadius)
            }
            #endif
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if compiler(>=6.2)
/// 不接收鼠标事件的 NSGlassEffectView。圆角只在变化时设置（不在 layout 里改，避免布局循环）。
@available(macOS 26.0, *)
private struct GlassBackdrop: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> PassthroughGlassView {
        let view = PassthroughGlassView()
        view.style = .regular
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ view: PassthroughGlassView, context: Context) {
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
    }
}

@available(macOS 26.0, *)
final class PassthroughGlassView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif

/// 是否在用 Liquid Glass（macOS 26 及以后）。
enum LiquidGlass {
    static var isAvailable: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}

// MARK: - 卡片

struct CardBackground: ViewModifier {
    var padding: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

extension View {
    func card(padding: CGFloat = 0) -> some View { modifier(CardBackground(padding: padding)) }

    /// 卡片容器：表面色、圆角裁切、细描边（里面通常是工具条 + 表格）。
    func cardContainer() -> some View {
        self
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

/// 卡片顶部的一行工具条。
struct CardToolbar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            // 放得下就正常排列；放不下（窗口窄、英文较长）就横向滚动，不撑出卡片。
            ViewThatFits(in: .horizontal) {
                row
                FadingHScroll { row }
            }
            .frame(height: 40)
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private var row: some View {
        HStack(spacing: 10) { content }
            .font(.system(size: 12))
            .controlSize(.small)
            .padding(.horizontal, 12)
    }
}

/// 有紧凑版本的工具条：先用完整版，放不下换紧凑版，还放不下再横向滚动。
struct AdaptiveCardToolbar<Full: View, Compact: View>: View {
    @ViewBuilder let full: Full
    @ViewBuilder let compact: Compact

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                row(full)
                row(compact)
                FadingHScroll { row(compact) }
            }
            .frame(height: 40)
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private func row<V: View>(_ content: V) -> some View {
        HStack(spacing: 10) { content }
            .font(.system(size: 12))
            .controlSize(.small)
            .padding(.horizontal, 12)
    }
}

/// 横向滚动的一行：内容超出时在被截断的一侧渐隐，提示还可以滚动（而不是像被裁掉）。
struct FadingHScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var contentFrame: CGRect = .zero
    @State private var viewportWidth: CGFloat = 0
    private let space = "FadingHScroll"

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
                .background(GeometryReader { g in
                    Color.clear.preference(key: FadingHScrollFrameKey.self, value: g.frame(in: .named(space)))
                })
        }
        .coordinateSpace(name: space)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { viewportWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in viewportWidth = w }
        })
        .onPreferenceChange(FadingHScrollFrameKey.self) { contentFrame = $0 }
        .mask(mask)
    }

    private var fadesLeading: Bool { contentFrame.minX < -1 }
    private var fadesTrailing: Bool { contentFrame.maxX > viewportWidth + 1 }

    private var mask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [fadesLeading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 28)
            Rectangle()
            LinearGradient(colors: [.black, fadesTrailing ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 28)
        }
    }
}

private struct FadingHScrollFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

/// 小标题（卡片内分组）。
struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - 按钮

/// 图标按钮：28×28，悬停时出现浅底。
struct IconButtonStyle: ButtonStyle {
    var active = false
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, active: active, tint: tint)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let active: Bool
        let tint: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? tint : (enabled ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.5)))
                .frame(minWidth: 28, minHeight: 28)
                .padding(.horizontal, 2)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? tint.opacity(0.14) : (hovering && enabled ? Theme.hover : .clear))
                )
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// 带文字的按钮：浅底描边；`prominent` 时用品牌色填充。
struct SoftButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        SoftBody(configuration: configuration, prominent: prominent, destructive: destructive)
    }

    private struct SoftBody: View {
        let configuration: Configuration
        let prominent: Bool
        let destructive: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let tint = destructive ? Color.red : Theme.accent
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent ? Color.white : (destructive ? Color.red : Color.primary))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(prominent ? tint.opacity(hovering ? 0.9 : 1) : (hovering ? Theme.hover : Theme.groupFill))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(prominent ? Color.clear : Theme.hairline, lineWidth: 1)
                )
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - 分段选择

/// 自绘的分段选择：浅底 + 选中项浮起。
struct SegmentedPills<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var symbol: ((Value) -> String)? = nil
    var iconOnly = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    selection = option
                } label: {
                    HStack(spacing: 4) {
                        if let symbol { Image(systemName: symbol(option)).font(.system(size: 10.5, weight: .semibold)) }
                        if !iconOnly || symbol == nil { Text(title(option)) }
                    }
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .padding(.horizontal, iconOnly ? 7 : 9)
                    .frame(height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? Theme.surface : Color.clear)
                            .shadow(color: .black.opacity(selected ? 0.12 : 0), radius: 1.5, y: 0.5)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(title(option))
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
            }
        }
        .padding(2)
        .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - 搜索框

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused(focus)
                .onExitCommand { text = ""; focus.wrappedValue = false }
                .accessibilityLabel(L("搜索"))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除搜索"))
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 32)
        .glassCapsule()
        .overlay(
            Capsule().strokeBorder(Theme.accent.opacity(focus.wrappedValue ? 0.65 : 0), lineWidth: 1.5)
        )
    }
}

// MARK: - 用量条

/// 细长的胶囊用量条（0...1）。不用 GeometryReader：按比例缩放填充层。
struct UsageBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.08))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color)
                    .scaleEffect(x: min(1, max(0, fraction)), y: 1, anchor: .leading)
            }
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

// MARK: - 小标签

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: - 品牌标记

/// 侧栏和菜单栏面板里的小号品牌标记：与应用图标同一造型（四段镜圈 + 脉搏线）。
struct BrandMark: View {
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, canvasSize in
            let s = canvasSize.width / 20
            let center = CGPoint(x: 8.6 * s, y: 8.4 * s)
            let radius = 6.0 * s
            let segments: [(Double, Double, Color)] = [(-36, 52, Theme.cpu), (60, 128, Theme.memory), (136, 214, Theme.diskRead), (222, 316, Theme.diskWrite)]
            for (start, end, color) in segments {
                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: .degrees(-end), endAngle: .degrees(-start), clockwise: false)
                context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 2.1 * s, lineCap: .round))
            }
            var handle = Path()
            let d = 0.7071
            handle.move(to: CGPoint(x: center.x + (radius + 1.6 * s) * d, y: center.y + (radius + 1.6 * s) * d))
            handle.addLine(to: CGPoint(x: 18.4 * s, y: 18.2 * s))
            context.stroke(handle, with: .color(.primary.opacity(0.8)), style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round))
            var pulse = Path()
            let pts: [(Double, Double)] = [(-3.8, 0.2), (-1.8, 0.2), (-0.8, -2.8), (0.6, 2.8), (1.6, -0.4), (3.8, -0.4)]
            for (i, p) in pts.enumerated() {
                let pt = CGPoint(x: center.x + p.0 * s, y: center.y + p.1 * s)
                if i == 0 { pulse.move(to: pt) } else { pulse.addLine(to: pt) }
            }
            context.stroke(pulse, with: .color(.primary.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 自绘开关：开启时始终是强调色（系统开关在窗口不活跃时变灰，看不出开关状态）。
/// 对辅助功能仍然是一个标准开关。
struct AccentSwitchStyle: ToggleStyle {
    var small = false
    /// false：只画开关（标题在别处），标题仍作为辅助功能标签。
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        AccentSwitch(configuration: configuration, small: small, showsLabel: showsLabel)
    }

    private struct AccentSwitch: View {
        let configuration: Configuration
        let small: Bool
        let showsLabel: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            HStack(spacing: 8) {
                if showsLabel { configuration.label }
                Button {
                    withAnimation(.snappy(duration: 0.18)) { configuration.isOn.toggle() }
                } label: {
                    ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(configuration.isOn ? Theme.accent : Color.primary.opacity(0.13))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(configuration.isOn ? 0 : 0.06), lineWidth: 1))
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1.2, y: 0.6)
                            .padding(2)
                    }
                    .frame(width: small ? 26 : 32, height: small ? 15 : 19)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .opacity(isEnabled ? 1 : 0.4)
            }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }
    }
}

// MARK: - 自检用的位置探针

/// 一个不接收鼠标的空 NSView。自检在窗口的视图树里按 id 找到它，换算成窗口坐标后合成真实的鼠标点按。
struct FrameProbe: NSViewRepresentable {
    let id: String

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.probeID = id
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) { view.probeID = id }
}

final class ProbeView: NSView {
    var probeID = ""

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 探针在窗口坐标里的位置（左下角为原点）。
    @MainActor static func locate(_ id: String, in window: NSWindow) -> NSRect? {
        func search(_ view: NSView) -> ProbeView? {
            if let probe = view as? ProbeView, probe.probeID == id { return probe }
            for sub in view.subviews { if let found = search(sub) { return found } }
            return nil
        }
        guard let root = window.contentView?.superview ?? window.contentView, let probe = search(root) else { return nil }
        return probe.convert(probe.bounds, to: nil)
    }
}

extension NSWindow {
    /// 工具栏里的搜索框：SwiftUI 的 searchable 生成的 NSSearchToolbarItem；找不到时在标题栏的视图树里找。
    @MainActor var toolbarSearchField: NSSearchField? {
        if let item = toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first { return item.searchField }
        func find(_ view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField { return field }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return (contentView?.superview).flatMap(find)
    }
}
