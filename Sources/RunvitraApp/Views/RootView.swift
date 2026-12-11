import AppKit
import SwiftUI
import RunvitraCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            List(selection: pageSelection) {
                ForEach(Page.SidebarGroup.allCases) { group in
                    Section(group.title) {
                        ForEach(group.pages) { page in
                            sidebarRow(page)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarStatus(performance: model.performance, diagnostics: model.diagnostics)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            PageContainer(page: model.page)
                .navigationTitle(model.page.title)
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: Text(model.page.searchPrompt))
        .toolbar { toolbarContent }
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
            Button("发送 \(request.signal.name)", role: .destructive) { model.perform(request) }
            Button("取消", role: .cancel) { model.signalRequest = nil }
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
            Button("取消", role: .cancel) { model.terminationRequest = nil }
        } message: { request in
            Text(request.message)
        }
        .overlay(alignment: .bottom) { ToastView() }
        .background(WindowAccessor { window in model.attach(window: window) })
        .onAppear {
            model.windowDidAppear()
            model.openWindowHandler = { id in openWindow(id: id) }
            model.openSettingsHandler = { openSettings() }
        }
        .onDisappear { model.windowDidDisappear() }
        .frame(minWidth: 820, minHeight: 520)
    }

    private func sidebarRow(_ page: Page) -> some View {
        Label {
            Text(page.title)
        } icon: {
            SymbolTile(systemImage: page.systemImage, color: page.tint, size: 20)
        }
        .tag(page.id)
        .help("\(page.title)（⌘\(String(page.shortcut.character))）")
        .accessibilityLabel(page.title)
    }

    private var pageSelection: Binding<Page.ID?> {
        Binding(
            get: { model.page.id },
            set: { id in
                if let id, let page = Page(rawValue: id) { model.page = page }
            }
        )
    }

    private var signalPresented: Binding<Bool> {
        Binding(
            get: { model.signalRequest != nil },
            set: { if !$0 { model.signalRequest = nil } }
        )
    }

    private var terminationPresented: Binding<Bool> {
        Binding(
            get: { model.terminationRequest != nil },
            set: { if !$0 { model.terminationRequest = nil } }
        )
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if settings.updateSpeed == .paused {
                Button {
                    model.refreshNow()
                } label: {
                    Label("更新已暂停，立即刷新", systemImage: "pause.circle")
                }
                .help("实时更新已暂停。点按刷新一次（⌘R）。")
            }
            Button {
                model.showRunTask = true
            } label: {
                Label("运行新任务", systemImage: "plus.app")
            }
            .help("运行新任务（⌘N）")
            Button {
                model.requestTermination(kind: .quit)
            } label: {
                Label("退出", systemImage: "xmark.circle")
            }
            .help("退出所选任务：应用可以先保存数据（⌘E）")
            .disabled(!model.canTerminateSelection)
            Menu {
                Picker("更新速度", selection: $settings.updateSpeed) {
                    ForEach(UpdateSpeed.allCases) { Text($0.title).tag($0) }
                }
                Button("立即刷新") { model.refreshNow() }
                Divider()
                Toggle("按类型分组", isOn: $settings.groupByType)
                Toggle("窗口置顶", isOn: $settings.alwaysOnTop)
                Divider()
                Button("强制退出所选任务…") { model.requestTermination(kind: .forceKill) }
                    .disabled(!model.canTerminateSelection)
                Button("导出当前快照为 CSV…") { model.exportCSV() }
                Divider()
                Button("收集系统诊断…") { model.diagnostics.sysdiagnose(model: model) }
                    .disabled(model.diagnostics.isBusy)
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
            .help("更多选项")
        }
    }
}

private struct PageContainer: View {
    @EnvironmentObject private var model: AppModel
    let page: Page

    var body: some View {
        switch page {
        case .processes:
            ProcessesView(store: model.store, performance: model.performance)
        case .performance:
            PerformanceView(performance: model.performance)
        case .appHistory:
            AppHistoryView(history: model.history)
        case .startup:
            StartupView(store: model.startup)
        case .users:
            UsersView(store: model.store)
        case .details:
            DetailsView(store: model.store)
        case .services:
            ServicesView(store: model.services)
        case .activity:
            ActivityView(store: model.store, performance: model.performance)
        }
    }
}

/// 侧边栏底部的整机概览：CPU、内存两条小曲线和网络速率；诊断任务进行中时显示进度。
/// 点按切换到「性能」页。
private struct SidebarStatus: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var performance: PerformanceStore
    @ObservedObject var diagnostics: DiagnosticsController

    var body: some View {
        let s = performance.system
        VStack(spacing: 8) {
            if let job = diagnostics.job {
                DiagnosticsProgress(job: job, startedAt: diagnostics.startedAt)
            }
            Button {
                model.page = .performance
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    row(title: "CPU",
                        value: Format.measured(s.cpu) { Format.percent($0.busy * 100, digits: 0) },
                        values: performance.cpu.values,
                        color: Theme.cpu)
                    row(title: "内存",
                        value: Format.measured(s.memory) { Format.percent($0.usedFraction * 100, digits: 0) },
                        values: performance.memory.values,
                        color: Theme.memory)
                    networkRow(s)
                    if settings.updateSpeed == .paused {
                        Label("更新已暂停", systemImage: "pause.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(10)
                .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("整机 CPU、内存与网络，点按打开「性能」页")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func row(title: String, value: String, values: [Double?], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.caption.weight(.medium)).monospacedDigit()
            }
            Sparkline(values: Array(values.suffix(40)), color: color, yMax: 100, capacity: 40)
                .frame(height: 18)
        }
    }

    private func networkRow(_ s: SystemMetrics) -> some View {
        let rx = Format.measured(s.totalReceiveRate) { Format.bitRate($0) }
        let tx = Format.measured(s.totalSendRate) { Format.bitRate($0) }
        return HStack(spacing: 6) {
            Circle().fill(Theme.netReceive).frame(width: 6, height: 6)
            Text("网络").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text("↓\(rx)  ↑\(tx)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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
                Text(job.title).font(.caption.weight(.medium)).lineLimit(1)
                if let startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text("已进行 \(Format.duration(context.date.timeIntervalSince(startedAt)))")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
