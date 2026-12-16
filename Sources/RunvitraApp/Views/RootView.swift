import AppKit
import SwiftUI
import RunvitraCore

/// 主窗口：系统的分栏布局。macOS 26 上侧栏是系统的 Liquid Glass 浮层，红绿灯由系统放在侧栏顶端；
/// 页面标题、搜索框和操作按钮放在窗口工具栏里，同样由系统画成玻璃。窄的时候可以收起侧栏。
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        let _ = RenderCounter.hit("RootView")
        NavigationSplitView(columnVisibility: $columns) {
            // 换强调色或语言时重建侧栏和页面，让自绘控件重新取色、文字换成新语言（窗口本身不重建）。
            Sidebar(model: model, page: model.page, performance: model.performance, diagnostics: model.diagnostics, thermal: model.thermal)
                .equatable()
                .navigationSplitViewColumnWidth(min: 196, ideal: Layout.sidebarWidth, max: 260)
                .id(ViewIdentity(accent: settings.accent, language: settings.language))
        } detail: {
            PageContainer(page: model.page)
                .padding(.top, 12)
                // 内容区始终等于窗口剩余的宽度：即使某个页面的最小宽度超出，也只在内容区右侧被裁掉。
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .navigationTitle(model.page.title)
                .navigationSubtitle(model.pageSubtitle ?? "")
                .modifier(PageSearch(prompt: model.page.searchPrompt, text: $model.searchText))
                .toolbar { PageToolbar(model: model, settings: settings) }
                .background(alignment: .topLeading) {
                    // ⌘F 聚焦工具栏里的搜索框。
                    Button("") { model.focusSearch() }
                        .keyboardShortcut("f")
                        .opacity(0)
                        .accessibilityHidden(true)
                }
                .id(ViewIdentity(accent: settings.accent, language: settings.language))
        }
        .frame(minWidth: 960, minHeight: 600)
        .mainWindowBackground()
        .sheet(isPresented: $model.showRunTask) {
            RunTaskSheet()
                .environmentObject(model)
        }
        .confirmationDialog(
            model.signalRequest?.title ?? "",
            isPresented: signalPresented,
            titleVisibility: .visible,
            presenting: model.signalRequest
        ) { request in
            Button(L("发送 \(request.signal.name)"), role: .destructive) { model.perform(request) }
            Button(L("取消"), role: .cancel) { model.signalRequest = nil }
        } message: { request in
            Text(request.message)
        }
        .confirmationDialog(
            model.terminationRequest?.title ?? "",
            isPresented: terminationPresented,
            titleVisibility: .visible,
            presenting: model.terminationRequest
        ) { request in
            Button(request.kind.title, role: .destructive) { model.perform(request) }
            Button(L("取消"), role: .cancel) { model.terminationRequest = nil }
        } message: { request in
            Text(request.message)
        }
        .overlay(alignment: .bottom) { ToastView() }
        .background(WindowAccessor { window in model.attach(window: window) })
        .onAppear {
            model.windowDidAppear()
            model.openWindowHandler = { id in openWindow(id: id) }
        }
        .onDisappear { model.windowDidDisappear() }
    }

    private var signalPresented: Binding<Bool> {
        Binding(get: { model.signalRequest != nil }, set: { if !$0 { model.signalRequest = nil } })
    }

    private var terminationPresented: Binding<Bool> {
        Binding(get: { model.terminationRequest != nil }, set: { if !$0 { model.terminationRequest = nil } })
    }
}

// MARK: - 侧栏

private struct Sidebar: View, Equatable {
    let model: AppModel
    let page: Page

    // 透镜和表格选择变化时不重算整列；诊断、温度和用量仍由对应子视图观察。
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.page == rhs.page && lhs.model === rhs.model
    }
    // 不观察 performance / thermal：每次采样只重绘用到它们的小卡片，不重排整列侧栏。
    let performance: PerformanceStore
    @ObservedObject var diagnostics: DiagnosticsController
    let thermal: ThermalStore

    var body: some View {
        let _ = RenderCounter.hit("Sidebar")
        // 窗口矮时先去掉 CPU / 内存小曲线卡片；还放不下就让整列滚动，不溢出窗口。
        ViewThatFits(in: .vertical) {
            column(showsPulse: true)
            column(showsPulse: false)
            ScrollView(.vertical, showsIndicators: false) { column(showsPulse: false) }
        }
    }

    private func column(showsPulse: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Page.SidebarGroup.allCases) { group in
                Text(group.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, group == Page.SidebarGroup.allCases.first ? 6 : 14)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(group.pages) { page in
                    SidebarItem(page: page, selected: self.page == page) {
                        if model.page != page { model.page = page }
                    }.equatable()
                }
            }

            Spacer(minLength: 12)

            VStack(spacing: 10) {
                if let job = diagnostics.job {
                    DiagnosticsProgress(job: job, startedAt: diagnostics.startedAt)
                }
                ManualFanNotice(thermal: thermal)
                if showsPulse {
                    PulseCard(performance: performance)
                }
                VersionTag(updates: model.updates) { model.page = .about }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }
}

/// 风扇处于手动模式时在侧栏底部提醒。
private struct ManualFanNotice: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore

    var body: some View {
        if thermal.snapshot?.anyManual == true {
            Button {
                model.page = .performance
                model.performanceDevice = PerfDevice.thermal.id
            } label: {
                Label(L("风扇为手动模式"), systemImage: "fanblades.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.fan)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Theme.fan.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// 换强调色或界面语言时用来重建视图。
struct ViewIdentity: Hashable {
    let accent: AccentChoice
    let language: AppLanguage
}

/// 侧栏底部：品牌 + 版本号；有新版本时显示一个小圆点。点按打开「关于」。
private struct VersionTag: View {
    @ObservedObject var updates: UpdateChecker
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                BrandMark(size: 16)
                Text("Runvitra")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if case .available? = updates.verdict {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                        .accessibilityLabel(L("有新版本"))
                }
                Text(UpdateChecker.currentVersion)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.groupFill, in: Capsule())
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(hovering ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .help(L("关于 Runvitra"))
        .accessibilityLabel(L("关于 Runvitra，版本 \(UpdateChecker.currentVersion)"))
    }
}

private struct SidebarItem: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.page == rhs.page && lhs.selected == rhs.selected
    }
    let page: Page
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                    .frame(width: 18)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.85))
                Spacer()
                if hovering && !selected {
                    Text("⌘\(String(page.shortcut.character))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.15) : (hovering ? Theme.hover : Color.clear))
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .background(FrameProbe(id: "sidebar.\(page.rawValue)"))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
        .help(L("\(page.title)（⌘\(String(page.shortcut.character))）"))
    }
}

/// 侧栏底部的整机脉搏：CPU、内存两条小曲线和网络速率。点按打开「性能」页。
private struct PulseCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var performance: PerformanceStore

    var body: some View {
        let _ = RenderCounter.hit("PulseCard")
        let s = performance.system
        Button {
            model.page = .performance
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                row("CPU", Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) }, performance.cpu.values, Theme.cpu)
                row(L("内存"), Format.measured(s.memory) { Format.percent($0.usedFraction * 100, digits: 0) }, performance.memory.values, Theme.memory)
                HStack(spacing: 6) {
                    Text(L("网络")).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("↓\(Format.measured(s.totalReceiveRate) { Format.bitRate($0) })  ↑\(Format.measured(s.totalSendRate) { Format.bitRate($0) })")
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.system(size: 11))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ title: String, _ value: String, _ values: [Double?], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            }
            Sparkline(values: Array(values.suffix(40)), color: color, yMax: 100, capacity: 40, axis: performance.sidebarAxis)
                .frame(height: 18)
        }
    }
}

/// 侧栏里正在进行的诊断任务（spindump / 系统诊断）。
private struct DiagnosticsProgress: View {
    let job: DiagnosticsController.Job
    let startedAt: Date?

    var body: some View {
        HStack(spacing: 8) {
            // 不用转圈动画：诊断要跑几分钟，动画会让主线程一直重绘；计时每秒更新一次就够了。
            Image(systemName: "stethoscope")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(job.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                if let startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(Format.duration(context.date.timeIntervalSince(startedAt)))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 工具栏

/// 只有带搜索提示的页面才在工具栏放搜索框。
private struct PageSearch: ViewModifier {
    let prompt: String?
    @Binding var text: String

    func body(content: Content) -> some View {
        if let prompt {
            content.searchable(text: $text, placement: .toolbar, prompt: Text(prompt))
        } else {
            content
        }
    }
}

/// 工具栏右侧：暂停提示，以及进程页的操作。
private struct PageToolbar: ToolbarContent {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    var body: some ToolbarContent {
        if settings.updateSpeed == .paused {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.refreshNow()
                } label: {
                    Label(L("已暂停"), systemImage: "pause.circle.fill")
                }
                .help(L("实时更新已暂停，点按刷新一次（⌘R）"))
            }
        }
        if model.page == .processes {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.showRunTask = true
                } label: {
                    Label(L("运行新任务"), systemImage: "plus")
                }
                .help(L("运行新任务（⌘N）"))

                Button {
                    model.showStopDialog = true
                } label: {
                    Label(L("退出所选进程"), systemImage: "xmark.octagon")
                }
                .disabled(!model.canTerminateSelection)
                .help(L("退出或强制退出所选进程（⌫）"))

                ProcessMoreMenu(model: model, settings: settings)
            }
        }
    }
}

/// 进程页工具栏里的「更多」菜单。
private struct ProcessMoreMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            Picker(L("更新速度"), selection: $settings.updateSpeed) {
                ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
            }
            Button(L("立即刷新")) { model.refreshNow() }
            Toggle(L("窗口置顶"), isOn: $settings.alwaysOnTop)
            Divider()
            Menu(L("发送信号")) {
                ForEach(ProcessSignal.menuOrder) { s in
                    Button(s.title) { model.requestSignal(s) }
                }
            }
            .disabled(model.selectedRecords.isEmpty)
            Button(L("对所选进程运行 Spindump…")) {
                if let r = model.selectedRecords.first { model.diagnostics.spindump(target: r, model: model) }
            }
            .disabled(model.selectedRecords.count != 1 || model.diagnostics.isBusy)
            Button(L("对所有进程运行 Spindump…")) { model.diagnostics.spindump(target: nil, model: model) }
                .disabled(model.diagnostics.isBusy)
            Button(L("收集系统诊断…")) { model.diagnostics.sysdiagnose(model: model) }
                .disabled(model.diagnostics.isBusy)
            Divider()
            if model.processLayout == .tree {
                Button(L("全部展开")) { model.collapsedTree.removeAll() }
                Button(L("全部收起")) { model.collapsedTree = Set((model.store.result?.processes ?? []).map(\.identity)) }
            } else if model.processLayout == .grouped {
                Button(L("展开所有应用")) { model.expandedGroups = Set(model.store.sections.flatMap(\.items).compactMap { if case .group(let g) = $0 { return g.id } else { return nil } }) }
                Button(L("收起所有应用")) { model.expandedGroups.removeAll() }
            }
            Button(L("恢复此透镜的默认列")) { model.resetLensColumns() }
            Divider()
            Button(L("导出 CSV…")) { model.exportCSV() }
            Button(L("清除 CPU 历史记录")) { model.clearCPUHistory() }
            Divider()
            Button(L("CPU 使用率窗口")) { openWindow(id: FloatingWindowID.cpuUsage) }
            Button(L("CPU 历史记录窗口")) { openWindow(id: FloatingWindowID.cpuHistory) }
            Button(L("GPU 历史记录窗口")) { openWindow(id: FloatingWindowID.gpuHistory) }
        } label: {
            Label(L("更多"), systemImage: "ellipsis.circle")
        }
        .help(L("更多"))
    }
}

// MARK: - 页面

enum Layout {
    static let sidebarWidth: CGFloat = 212
}

private struct PageContainer: View {
    @EnvironmentObject private var model: AppModel
    let page: Page

    var body: some View {
        let _ = RenderCounter.hit("PageContainer")
        switch page {
        case .processes:
            ProcessesView(store: model.store, performance: model.performance)
        case .performance:
            PerformanceView(performance: model.performance, thermal: model.thermal)
        case .appHistory:
            AppHistoryView(history: model.history).pageCard()
        case .startup:
            StartupView(store: model.startup).pageCard()
        case .users:
            UsersView(store: model.store).pageCard()
        case .services:
            ServicesView(store: model.services).pageCard()
        case .settings:
            SettingsPage().pageCard()
        case .about:
            AboutPage()
        }
    }
}

private extension View {
    /// 工具栏和两栏共用窗口底色，避免详情背景在侧栏边缘形成一块矩形色差。
    @ViewBuilder
    func mainWindowBackground() -> some View {
        if #available(macOS 26, *) {
            containerBackground(Theme.canvas, for: .window)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            background(Theme.canvas)
        }
    }

    /// 普通页面：整页内容放进一张卡片，与进程页同一网格。
    func pageCard() -> some View {
        self
            .scrollContentBackground(.hidden)
            .cardContainer()
            .padding(.horizontal, Theme.pagePadding)
            .padding(.bottom, Theme.panelInset)
    }
}
