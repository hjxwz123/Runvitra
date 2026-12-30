import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RunvitraCore
import RunvitraMac

// 设置页（在主窗口里，⌘,）：左侧分类，右侧卡片。原来的设置窗口合并到这里。

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, menuBar, history, alerts, updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("通用")
        case .appearance: return L("外观")
        case .menuBar: return L("菜单栏与程序坞")
        case .history: return L("应用历史")
        case .alerts: return L("提醒")
        case .updates: return L("更新")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "circle.lefthalf.filled"
        case .menuBar: return "menubar.rectangle"
        case .history: return "clock.arrow.circlepath"
        case .alerts: return "bell.badge"
        case .updates: return "arrow.triangle.2.circlepath"
        }
    }

    var tint: Color {
        switch self {
        case .general: return Theme.users
        case .appearance: return Theme.memory
        case .menuBar: return Theme.cpu
        case .history: return Theme.history
        case .alerts: return Theme.netSend
        case .updates: return Theme.accent
        }
    }
}

struct SettingsPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let _ = RenderCounter.hit("SettingsPage")
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsCategory.allCases) { category in
                    CategoryButton(category: category, selected: model.settingsCategory == category) {
                        model.settingsCategory = category
                    }
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 180)
            .background(Theme.raised.opacity(0.5))
            Rectangle().fill(Theme.hairline).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.settingsCategory {
                    case .general: GeneralSettings()
                    case .appearance: AppearanceSettings()
                    case .menuBar: MenuBarSettings()
                    case .history: HistorySettings()
                    case .alerts: AlertSettingsView()
                    case .updates: UpdateCard(updates: model.updates, showAutoToggle: true)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct CategoryButton: View {
    let category: SettingsCategory
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: category.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                    .frame(width: 18)
                Text(category.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.14) : (hovering ? Theme.hover : .clear))
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.title)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
    }
}

// MARK: - 组件

/// 设置卡片：标题 + 若干行，行之间细分隔线。
struct SettingsSection<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionLabel(title).padding(.leading, 4) }
            VStack(spacing: 0) { content }
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
    }
}

extension View {
    /// 设置卡片里每一行顶部的细分隔线（第一行的线与卡片描边重合）。
    func settingsRowSeparator() -> some View {
        overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 14) }
    }
}

/// 一行设置：左边标题（可带一行说明），右边控件。
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .settingsRowSeparator()
    }
}

private struct SwitchControl: View {
    @Binding var isOn: Bool
    var label: String

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(AccentSwitchStyle(showsLabel: false))
    }
}

private struct MenuControl<Value: Hashable, Options: RandomAccessCollection>: View where Options.Element == Value {
    let label: String
    @Binding var selection: Value
    let options: Options
    let title: (Value) -> String

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(Array(options), id: \.self) { Text(title($0)).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }
}

// MARK: - 通用

private struct GeneralSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = true

    @State private var launchedLanguage = Localization.language

    var body: some View {
        SettingsSection(L("语言")) {
            SettingRow(title: L("界面语言"), detail: languageDetail) {
                HStack(spacing: 8) {
                    if needsRelaunch {
                        Button(L("重新打开")) { model.relaunch() }
                            .buttonStyle(SoftButtonStyle())
                    }
                    MenuControl(label: L("界面语言"), selection: $settings.language, options: AppLanguage.allCases, title: \.displayName)
                }
            }
        }
        SettingsSection(L("启动与退出")) {
            LaunchAtLoginRow(startup: model.startup)
            SettingRow(title: L("登录时只在菜单栏运行")) {
                SwitchControl(isOn: $settings.launchHiddenAtLogin, label: L("登录时只在菜单栏运行"))
                    .disabled(!showMenuBarExtra)
            }
            SettingRow(title: L("关闭窗口后在后台运行")) {
                SwitchControl(isOn: $keepRunning, label: L("关闭窗口后在后台运行"))
                    .disabled(!showMenuBarExtra)
            }
        }
        SettingsSection(L("数据")) {
            SettingRow(title: L("更新速度")) {
                MenuControl(label: L("更新速度"), selection: $settings.updateSpeed, options: UpdateSpeed.allCases, title: \.title)
            }
            SettingRow(title: L("CPU 百分比")) {
                MenuControl(label: L("CPU 百分比"), selection: $settings.cpuMode, options: CPUPercentMode.allCases, title: \.label)
            }
            SettingRow(title: L("单元格用量条")) {
                SwitchControl(isOn: $settings.heatColoring, label: L("单元格用量条"))
            }
        }
        SettingsSection(L("窗口")) {
            SettingRow(title: L("窗口置顶")) {
                SwitchControl(isOn: $settings.alwaysOnTop, label: L("窗口置顶"))
            }
        }
        SettingsSection(L("风扇")) {
            FanHelperRow(thermal: model.thermal)
        }
    }
}

extension GeneralSettings {
    /// 系统提供的菜单项（编辑、窗口等）要重新打开后才切换语言。
    fileprivate var needsRelaunch: Bool { settings.language.resolved != launchedLanguage }

    fileprivate var languageDetail: String? {
        needsRelaunch ? L("系统菜单在重新打开后切换") : nil
    }
}

/// 「登录时打开 Runvitra」：通过 SMAppService.mainApp 注册为登录项，只管理 Runvitra 自己。
private struct LaunchAtLoginRow: View {
    @ObservedObject var startup: StartupStore

    var body: some View {
        let status = startup.thisApp?.status
        SettingRow(title: L("登录时打开 Runvitra"), detail: detail(status)) {
            HStack(spacing: 8) {
                if status == .requiresApproval {
                    Button(L("登录项设置")) { StartupItemsReader.openLoginItemsSettings() }
                        .buttonStyle(SoftButtonStyle())
                }
                SwitchControl(isOn: Binding(
                    get: { status == .enabled || status == .requiresApproval },
                    set: { startup.setThisApp(enabled: $0) }
                ), label: L("登录时打开 Runvitra"))
                .disabled(startup.thisApp == nil)
            }
        }
        .onAppear { startup.refreshThisApp() }
    }

    private func detail(_ status: StartupItem.Status?) -> String? {
        if startup.thisApp == nil {
            if startup.isRefreshingThisApp { return L("正在检查…") }
            return L("需要以 Runvitra.app 运行")
        }
        if status == .requiresApproval { return L("等待在「登录项与扩展」中批准") }
        return startup.message
    }
}

// MARK: - 外观

private struct AppearanceSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @State private var choosingIcon = false
    @State private var removingIcon = false

    var body: some View {
        SettingsSection(L("主题")) {
            HStack(spacing: 14) {
                ForEach(AppAppearance.allCases) { option in
                    ThemeChoice(option: option, selected: settings.appearance == option) {
                        settings.appearance = option
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .settingsRowSeparator()
        }
        SettingsSection(L("应用图标")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(AppIconChoice.allCases.filter { $0 != .custom || settings.hasCustomIcon }) { choice in
                        let selected = choice == settings.appIcon
                        Button {
                            if !selected { settings.appIcon = choice }
                        } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: choice.preview)
                                    .resizable().interpolation(.high).frame(width: 64, height: 64)
                                    .accessibilityHidden(true)
                                Text(choice.title).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            }
                            .frame(width: 80).padding(.vertical, 7)
                            .background(selected ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 2 : 1))
                            .overlay(alignment: .topTrailing) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Theme.accent)
                                        .padding(5).accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        choosingIcon = true
                    } label: {
                        Label(settings.hasCustomIcon ? L("更换图片…") : L("选择图片…"), systemImage: "photo")
                    }
                    .buttonStyle(SoftButtonStyle())
                    if settings.importingIcon { ProgressView().controlSize(.small) }
                    if settings.hasCustomIcon {
                        Button(L("移除自定义图标"), role: .destructive) { removingIcon = true }
                            .buttonStyle(.link)
                            .confirmationDialog(L("移除自定义图标？"), isPresented: $removingIcon) {
                                Button(L("移除自定义图标"), role: .destructive) {
                                    do { try settings.removeCustomIcon() }
                                    catch { model.show(error.localizedDescription, isError: true) }
                                }
                            }
                    }
                }
                .fileImporter(isPresented: $choosingIcon, allowedContentTypes: [.png, .jpeg, .heic, .tiff, .icns, .webP]) { result in
                    Task { @MainActor in
                        do { try await settings.importIcon(from: result.get()) }
                        catch { model.show(L("无法导入图标，请选择有效的图片或 ICNS 文件。"), isError: true) }
                    }
                }
                Text(settings.dockIconMode == .appIcon
                     ? L("用于应用内和运行时的程序坞。访达仍显示默认图标。")
                     : L("程序坞正在显示实时图表。切回「应用图标」后会使用所选图标。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .disabled(settings.importingIcon)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).settingsRowSeparator()
        }
        SettingsSection(L("强调色")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ForEach(AccentChoice.allCases) { choice in
                        AccentSwatch(choice: choice, selected: settings.accent == choice) {
                            settings.accent = choice
                        }
                    }
                }
                Text(settings.accent.title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsRowSeparator()
        }
    }
}

/// 主题缩略图：一个小窗口（侧栏 + 内容卡片）；「跟随系统」左右各半。
private struct ThemeChoice: View {
    let option: AppAppearance
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    switch option {
                    case .light: mock(dark: false)
                    case .dark: mock(dark: true)
                    case .system:
                        mock(dark: false)
                        mock(dark: true).mask(HStack(spacing: 0) { Color.clear; Color.black })
                    }
                }
                .frame(width: 124, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 2.5 : 1)
                )
                Text(option.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("主题：\(option.title)"))
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
    }

    private func mock(dark: Bool) -> some View {
        let canvas = dark ? Color(white: 0.08) : Color(white: 0.95)
        let side = dark ? Color(white: 0.11) : Color(white: 0.90)
        let card = dark ? Color(white: 0.15) : Color.white
        let line = dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    Circle().fill(Color.red.opacity(0.8)).frame(width: 4, height: 4)
                    Circle().fill(Color.yellow.opacity(0.8)).frame(width: 4, height: 4)
                    Circle().fill(Color.green.opacity(0.8)).frame(width: 4, height: 4)
                }
                .padding(.bottom, 4)
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 22, height: 5)
                ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 18, height: 4) }
                Spacer()
            }
            .padding(6)
            .frame(width: 36)
            .frame(maxHeight: .infinity)
            .background(side)
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(card).frame(height: 14)
                RoundedRectangle(cornerRadius: 3).fill(card)
                    .overlay(alignment: .bottomLeading) {
                        Path { p in
                            p.move(to: CGPoint(x: 4, y: 30))
                            p.addCurve(to: CGPoint(x: 70, y: 12), control1: CGPoint(x: 30, y: 4), control2: CGPoint(x: 40, y: 36))
                        }
                        .stroke(Theme.accent, lineWidth: 1.5)
                    }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvas)
        }
    }
}

private struct AccentSwatch: View {
    let choice: AccentChoice
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if choice == .system {
                    Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
                } else {
                    Circle().fill(choice.color)
                }
                if selected {
                    Circle().fill(.white).frame(width: 7, height: 7)
                }
            }
            .frame(width: 22, height: 22)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? choice.color.opacity(0.8) : .clear, lineWidth: 2))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(choice.title)
        .accessibilityLabel(L("强调色：\(choice.title)"))
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
    }
}

// MARK: - 菜单栏与程序坞

private struct MenuBarSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true

    var body: some View {
        SettingsSection(L("菜单栏图标")) {
            SettingRow(title: L("显示菜单栏图标")) {
                SwitchControl(isOn: $showMenuBarExtra, label: L("显示菜单栏图标"))
            }
            SettingRow(title: L("图标内容")) {
                MenuControl(label: L("图标内容"), selection: $settings.menuBarLabel, options: MenuBarLabelStyle.allCases, title: \.title)
                    .disabled(!showMenuBarExtra)
            }
        }
        SettingsSection(L("程序坞")) {
            SettingRow(title: L("程序坞图标")) {
                MenuControl(label: L("程序坞图标"), selection: $settings.dockIconMode, options: DockIconMode.allCases, title: \.title)
            }
        }
    }
}

// MARK: - 应用历史

private struct HistorySettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    @AppStorage(SettingsKeys.keepRunningInMenuBar) private var keepRunning = true
    @State private var confirmClear = false

    var body: some View {
        SettingsSection(L("记录")) {
            SettingRow(title: L("记录应用历史")) {
                SwitchControl(isOn: $settings.historyEnabled, label: L("记录应用历史"))
            }
            SettingRow(title: L("在后台运行时也记录"), detail: L("开启后，关闭主窗口仍按所选更新速度记录应用资源用量。")) {
                SwitchControl(isOn: $settings.historyInBackground, label: L("在后台运行时也记录"))
                    .disabled(!(showMenuBarExtra && keepRunning))
            }
            SettingRow(title: L("保留时间")) {
                Stepper(L("\(settings.historyRetentionDays) 天"), value: $settings.historyRetentionDays, in: 1...90)
                    .font(.system(size: 12).monospacedDigit())
                    .fixedSize()
            }
        }
        SettingsSection(L("数据")) {
            SettingRow(title: L("历史文件"), detail: model.history.fileURL.path) {
                HStack(spacing: 6) {
                    Button(L("在访达中显示")) { revealHistory() }
                        .buttonStyle(SoftButtonStyle())
                    Button(L("清空…")) { confirmClear = true }
                        .buttonStyle(SoftButtonStyle(destructive: true))
                }
            }
        }
        .confirmationDialog(L("清空全部应用历史记录？"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) { model.history.clear() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("此操作不能撤销。"))
        }
    }

    private func revealHistory() {
        let url = model.history.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }
}

// MARK: - 提醒

private struct AlertSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsSection {
            SettingRow(title: L("CPU 或内存持续过高时提醒"), detail: notificationDetail) {
                SwitchControl(isOn: $settings.alerts.enabled, label: L("提醒"))
            }
        }
        SettingsSection(L("阈值")) {
            sliderRow(L("单个进程 CPU 高于"), value: $settings.alerts.processCPUPercent,
                      range: 10...(settings.cpuMode == .perCore ? 800 : 100), step: 5) { Format.percent($0, digits: 0) }
            sliderRow(L("单个进程内存高于"), value: memoryGB, range: 0.5...64, step: 0.5) { Format.fixed($0, 1) + " GB" }
            sliderRow(L("整机 CPU 高于"), value: $settings.alerts.systemCPUPercent, range: 10...100, step: 5) { Format.percent($0, digits: 0) }
            sliderRow(L("整机内存已用高于"), value: $settings.alerts.systemMemoryPercent, range: 10...100, step: 5) { Format.percent($0, digits: 0) }
            SettingRow(title: L("持续时间")) {
                Stepper(L("\(Int(settings.alerts.sustainSeconds)) 秒"), value: $settings.alerts.sustainSeconds, in: 10...600, step: 10)
                    .font(.system(size: 12).monospacedDigit()).fixedSize()
            }
            SettingRow(title: L("同一对象最短间隔")) {
                Stepper(L("\(Int(settings.alerts.cooldownSeconds / 60)) 分钟"), value: $settings.alerts.cooldownSeconds, in: 60...7200, step: 60)
                    .font(.system(size: 12).monospacedDigit()).fixedSize()
            }
        }
        .disabled(!settings.alerts.enabled)
        .opacity(settings.alerts.enabled ? 1 : 0.55)
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String) -> some View {
        SettingRow(title: title) {
            HStack(spacing: 10) {
                Slider(value: value, in: range).frame(width: 200).tint(Theme.accent)
                    .onChange(of: value.wrappedValue) { _, v in
                        let snapped = (v / step).rounded() * step
                        if abs(snapped - v) > 0.0001 { value.wrappedValue = snapped }
                    }
                Text(format(value.wrappedValue)).font(.system(size: 12).monospacedDigit()).frame(width: 56, alignment: .trailing)
            }
        }
    }

    /// 只在通知没有被允许时提示。
    private var notificationDetail: String? {
        model.alerts.notificationStatus == .granted ? nil : L("通知：\(model.alerts.notificationStatus.title)")
    }

    private var memoryGB: Binding<Double> {
        Binding(
            get: { Double(settings.alerts.processMemoryBytes) / 1_073_741_824 },
            set: { settings.alerts.processMemoryBytes = UInt64($0 * 1_073_741_824) }
        )
    }
}

// MARK: - 风扇助手

private struct FanHelperRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        SettingRow(title: L("免密码调节风扇"), detail: detail) {
            switch thermal.helperState {
            case .ready:
                Button(L("移除…")) { thermal.removeHelper(model: model) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(thermal.busy)
            case .notInstalled:
                Button(L("开启…")) { thermal.installHelper(model: model) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(thermal.busy)
            case .outdated, .invalid:
                Button(L("重新安装…")) { thermal.installHelper(model: model) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(thermal.busy)
            }
        }
        .onAppear { thermal.refreshHelperState() }
    }

    private var detail: String? {
        switch thermal.helperState {
        case .ready: return L("已开启")
        case .notInstalled: return nil
        case .outdated: return L("需要更新")
        case .invalid: return L("助手权限不正确")
        }
    }
}

// MARK: - 更新

/// 设置页「更新」：版本、检查更新按钮和结果。
struct UpdateCard: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var updates: UpdateChecker
    var showAutoToggle = false

    var body: some View {
        SettingsSection(showAutoToggle ? L("更新") : nil) {
            SettingRow(title: "Runvitra \(UpdateChecker.currentVersion)", detail: statusText) {
                Button {
                    Task { await updates.check() }
                } label: {
                    if updates.isChecking {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("正在检查…")) }
                    } else {
                        Text(L("检查更新"))
                    }
                }
                .buttonStyle(SoftButtonStyle(prominent: true))
                .disabled(updates.isChecking)
            }
            if case .available(let release) = updates.verdict {
                ReleaseRow(release: release, updates: updates)
            }
            if showAutoToggle {
                SettingRow(title: L("启动时自动检查")) {
                    SwitchControl(isOn: $settings.autoCheckUpdates, label: L("启动时自动检查"))
                }
            }
        }
    }

    private var statusText: String? {
        switch updates.verdict {
        case .none: return nil
        case .upToDate?: return L("已是最新版本")
        case .available(let r)?: return L("有新版本 \(r.version?.description ?? r.tagName)")
        case .noReleases?: return L("还没有发布版本")
        case .failed(let message)?: return L("检查失败：\(message)")
        }
    }
}

private struct ReleaseRow: View {
    let release: GitHubRelease
    let updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(release.name?.isEmpty == false ? release.name! : release.tagName)
                    .font(.system(size: 13, weight: .semibold))
                if let date = release.publishedAt {
                    Text(DateText.string(date)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("发布页")) { NSWorkspace.shared.open(release.htmlURL) }
                    .buttonStyle(SoftButtonStyle())
                Button(updates.isApplying ? L("正在更新…")
                    : release.appArchive == nil ? L("前往下载") : L("下载 \(release.appArchive!.name)")) {
                    updates.openDownload(release)
                }
                .buttonStyle(SoftButtonStyle(prominent: true))
                .disabled(updates.isApplying)
            }
            if let body = release.body, !body.isEmpty {
                Text(body)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(8)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .settingsRowSeparator()
    }
}
