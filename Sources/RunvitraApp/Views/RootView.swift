import AppKit
import SwiftUI
import RunvitraCore

/// 主窗口：自绘侧栏 + 与内容同一网格的页眉（隐藏系统标题栏，红绿灯浮在侧栏上）。
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = RenderCounter.hit("RootView")
        HStack(spacing: 0) {
            // 换强调色或语言时重建侧栏和页面，让自绘控件重新取色、文字换成新语言（窗口本身不重建）。
            Sidebar(performance: model.performance, diagnostics: model.diagnostics, thermal: model.thermal)
                .frame(width: 212)
                .id(ViewIdentity(accent: settings.accent, language: settings.language))
            Rectangle().fill(Theme.hairline).frame(width: 1)
            VStack(spacing: 0) {
                PageHeader()
                PageContainer(page: model.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // 内容区始终等于窗口剩余的宽度：即使某个页面的最小宽度超出，也只在内容区右侧被裁掉，
            // 不会把整个窗口（包括侧栏）挤出屏幕。
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .background(Theme.canvas)
            .id(ViewIdentity(accent: settings.accent, language: settings.language))
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.canvas)
        .sheet(isPresented: $model.showRunTask) {
            RunTaskSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showLicense) {
            LicenseSheet()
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
        .frame(minWidth: 960, minHeight: 600)
    }

    private var signalPresented: Binding<Bool> {
        Binding(get: { model.signalRequest != nil }, set: { if !$0 { model.signalRequest = nil } })
    }

    private var terminationPresented: Binding<Bool> {
        Binding(get: { model.terminationRequest != nil }, set: { if !$0 { model.terminationRequest = nil } })
    }
}

// MARK: - 侧栏

private struct Sidebar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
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
        .background(Theme.sidebar)
    }

    private func column(showsPulse: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 与页眉同高：红绿灯在这一行，导航的第一项与内容区顶端对齐。
            Color.clear.frame(height: Layout.headerHeight - 8)

            ForEach(Page.SidebarGroup.allCases) { group in
                Text(group.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(group.pages) { page in
                    SidebarItem(page: page, selected: model.page == page) { model.page = page }
                }
            }

            Spacer(minLength: 12)

            VStack(spacing: 8) {
                if let job = diagnostics.job {
                    DiagnosticsProgress(job: job, startedAt: diagnostics.startedAt)
                }
                ManualFanNotice(thermal: thermal)
                if showsPulse {
                    PulseCard(performance: performance)
                }
                VersionTag(updates: model.updates) { model.page = .about }
            }
            .padding(.horizontal, 12)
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

private struct SidebarItem: View {
    let page: Page
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? page.tint : Color.secondary)
                    .frame(width: 18)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.8))
                Spacer()
                if hovering && !selected {
                    Text("⌘\(String(page.shortcut.character))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Theme.surface : (hovering ? Theme.hover : Color.clear))
                    .shadow(color: .black.opacity(selected ? 0.06 : 0), radius: 2, y: 1)
            )
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(page.tint).frame(width: 3, height: 14).offset(x: 1)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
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
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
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
            Sparkline(values: Array(values.suffix(40)), color: color, yMax: 100, capacity: 40)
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
            ProgressView().controlSize(.small)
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

// MARK: - 页眉

private struct PageHeader: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @FocusState private var searchFocused: Bool

    var body: some View {
        let _ = RenderCounter.hit("PageHeader")
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.page.title)
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = model.pageSubtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 16)
            if settings.updateSpeed == .paused {
                Button {
                    model.refreshNow()
                } label: {
                    Label(L("已暂停"), systemImage: "pause.circle.fill")
                }
                .buttonStyle(SoftButtonStyle())
                .help(L("实时更新已暂停，点按刷新一次（⌘R）"))
            }
            if let prompt = model.page.searchPrompt {
                SearchField(text: $model.searchText, prompt: prompt, focus: $searchFocused)
                    .frame(minWidth: 150, idealWidth: 250, maxWidth: 250)
            }
            if model.page == .processes {
                ProcessActions()
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .frame(height: Layout.headerHeight)
        .background(alignment: .topLeading) {
            // ⌘F 聚焦搜索框。
            Button("") { searchFocused = true }
                .keyboardShortcut("f")
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

/// 进程页页眉右侧的操作。
private struct ProcessActions: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 2) {
            Button {
                model.showRunTask = true
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(IconButtonStyle())
            .help(L("运行新任务（⌘N）"))
            .accessibilityLabel(L("运行新任务"))

            Button {
                model.showStopDialog = true
            } label: {
                Image(systemName: "xmark.octagon")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(!model.canTerminateSelection)
            .help(L("退出或强制退出所选进程（⌫）"))
            .accessibilityLabel(L("退出所选进程"))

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
                Button(L("清除 CPU 历史记录")) { model.performance.clearCPUHistory() }
                Divider()
                Button(L("CPU 使用率窗口")) { openWindow(id: FloatingWindowID.cpuUsage) }
                Button(L("CPU 历史记录窗口")) { openWindow(id: FloatingWindowID.cpuHistory) }
                Button(L("GPU 历史记录窗口")) { openWindow(id: FloatingWindowID.gpuHistory) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 30, height: 28)
            .help(L("更多"))
            .accessibilityLabel(L("更多"))
        }
    }
}

// MARK: - 页面

enum Layout {
    /// 页眉高度：页眉内容的中线在 y = 31，按钮（28 高）在标题栏拖动区（28）之下大半部分。
    static let headerHeight: CGFloat = 62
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
        case .repository:
            RepositoryPage()
        case .about:
            AboutPage()
        }
    }
}

private extension View {
    /// 普通页面：整页内容放进一张卡片，与进程页同一网格。
    func pageCard() -> some View {
        self
            .scrollContentBackground(.hidden)
            .cardContainer()
            .padding(.horizontal, Theme.pagePadding)
            .padding(.bottom, Theme.pagePadding)
    }
}
