import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac
import UniformTypeIdentifiers

/// 所选进程的检查器（对应活动监视器的「检查」窗口和 Windows 的「属性」）。
struct ProcessInspector: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, memory, statistics, files
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return L("概览")
            case .memory: return L("内存")
            case .statistics: return L("统计")
            case .files: return L("文件和端口")
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var store: ProcessStore
    let identity: ProcessIdentity?

    @State private var signature: CodeSignatureInfo?
    @State private var signaturePath: String?
    @State private var priority: PriorityLevel = .normal
    @State private var sampling = false
    @State private var breakdown: Result<ProcessMemoryBreakdown, MeasurementStatusError>?
    @State private var files: Result<[OpenFileEntry], MeasurementStatusError>?
    @State private var loadingFiles = false

    var body: some View {
        let _ = RenderCounter.hit("ProcessInspector")
        VStack(spacing: 0) {
            if let identity, let r = store.recordsByIdentity[identity] {
                header(r)
                SegmentedPills(options: Tab.allCases, selection: $model.inspectorTab, title: { $0.title })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                ScrollView {
                    Group {
                        switch model.inspectorTab {
                        case .overview: overview(r)
                        case .memory: memory(r)
                        case .statistics: statistics(r)
                        case .files: openFiles(r)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: r.executablePath) { await loadSignature(path: r.executablePath) }
                .task(id: identity) {
                    priority = PriorityLevel.nearest(toNice: r.nice ?? 0)
                    breakdown = nil
                    files = nil
                    if model.inspectorTab == .memory { await loadBreakdown(r.pid) }
                    if model.inspectorTab == .files { await loadFiles(r.pid) }
                }
                .onChange(of: model.inspectorTab) { _, newTab in
                    Task {
                        if newTab == .memory && breakdown == nil { await loadBreakdown(r.pid) }
                        if newTab == .files && files == nil { await loadFiles(r.pid) }
                    }
                }
            } else if let identity {
                placeholder(title: L("PID \(identity.pid) 已退出"))
            } else {
                placeholder(title: L("选择一个进程"))
            }
        }
    }

    private func placeholder(title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "cursorarrow.click.2").font(.system(size: 22)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ r: ProcessRecord) -> some View {
        HStack(spacing: 10) {
            FileIcon(path: r.executablePath, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                Text("PID \(String(r.pid)) · \(r.userName)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.easeOut(duration: 0.18)) { model.showInspector = false }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle())
            .help(L("关闭检查器"))
            .accessibilityLabel(L("关闭检查器"))
        }
        .padding(12)
    }

    // MARK: 概览

    @ViewBuilder
    private func overview(_ r: ProcessRecord) -> some View {
        let mode = settings.cpuMode
        let cores = store.logicalCores
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2(L("基本信息")) {
                Row(L("父进程")) {
                    Button(L("\(store.parentName(of: r) ?? "—")（\(String(r.parentPID))）")) {
                        if let parent = store.recordsByPID[r.parentPID] { select(parent.identity) }
                    }
                    .buttonStyle(.link)
                    .disabled(store.recordsByPID[r.parentPID] == nil)
                }
                Row(L("进程组"), a.processGroupID.map(String.init) ?? "—")
                Row(L("用户"), L("\(r.userName)（uid \(r.uid)）"))
                Row(L("状态"), r.runState.label)
                Row(L("种类"), r.architecture.label)
                Row(L("启动时间"), DateText.string(r.startDate))
                Row(L("已运行"), Format.duration(Date().timeIntervalSince(r.startDate)))
                Row(L("发布者"), signatureText)
                Row(L("沙盒"), Format.measured(a.sandboxed) { $0 ? L("是（App Sandbox）") : L("否") })
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("路径")).foregroundStyle(.secondary)
                    Text(r.executablePath ?? L("无权限"))
                        .font(.system(size: 11).monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section2(L("资源")) {
                Row("CPU", Format.measured(r.cpuCorePercent) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) })
                Row(L("CPU 时间"), Format.measured(r.cpuTimeTotal) { Format.cpuTime($0) })
                Row(L("内存"), Format.measured(r.memoryFootprint) { Format.bytes($0) })
                Row(L("线程"), Format.measured(r.threadCount) { String($0) })
                Row(L("磁盘读取 / 写入"), Format.measured(r.diskReadRate) { Format.byteRate($0) } + " / " + Format.measured(r.diskWriteRate) { Format.byteRate($0) })
                Row(L("网络接收 / 发送"), Format.measured(a.networkReceiveRate) { Format.byteRate($0) } + " / " + Format.measured(a.networkSendRate) { Format.byteRate($0) })
                Row("GPU", Format.measured(a.gpuPercent) { Format.percent($0) })
                Row(L("监听端口"), Format.measured(a.ports) { $0.isEmpty ? L("无") : $0.listening.map(\.description).joined(separator: "\n") })
                Row(L("已建立的 TCP 连接"), Format.measured(a.ports) { String($0.establishedTCP) })
                Row(L("CPU 功耗"), Format.measured(a.cpuPowerMilliwatts) { Format.power(milliwatts: $0) })
                Row(L("阻止睡眠"), Format.measured(a.sleepAssertions) { $0.isEmpty ? L("否") : $0.joined(separator: "\n") })
            }

            Section2(L("操作")) {
                FlowButtons {
                    Button(L("退出")) { model.requestTermination(kind: .quit, rowIDs: [AppModel.rowID(for: r.identity)]) }
                    Button(L("强制退出…")) { model.requestTermination(kind: .forceKill, rowIDs: [AppModel.rowID(for: r.identity)]) }
                    Button(L("在访达中显示")) { model.revealInFinder([r]) }
                        .disabled(r.executablePath == nil)
                }
                FlowButtons {
                    Button(sampling ? L("正在取样…") : L("取样…")) { sample(r) }
                        .disabled(sampling)
                        .help(L("调用 /usr/bin/sample 记录 3 秒调用栈"))
                    Button("Spindump…") { model.diagnostics.spindump(target: r, model: model) }
                        .disabled(model.diagnostics.isBusy)
                        .help(L("需要管理员密码"))
                    Menu(L("发送信号")) {
                        ForEach(ProcessSignal.menuOrder) { s in
                            Button(s.title) { model.requestSignal(s, identities: [r.identity]) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                HStack(spacing: 8) {
                    Text(L("优先级")).foregroundStyle(.secondary)
                    Spacer()
                    Picker(L("优先级"), selection: $priority) {
                        ForEach(PriorityLevel.allCases, id: \.self) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(L("应用@@按钮")) { applyPriority(r) }
                        .buttonStyle(SoftButtonStyle())
                        .help(L("普通用户只能降低自己进程的优先级（nice）"))
                }
            }
        }
    }

    // MARK: 内存

    @ViewBuilder
    private func memory(_ r: ProcessRecord) -> some View {
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2(L("内存")) {
                Row(L("内存"), Format.measured(r.memoryFootprint) { Format.bytes($0) })
                Row(L("实际内存"), Format.measured(r.residentMemory) { Format.bytes($0) })
                Row(L("峰值内存"), Format.measured(a.peakFootprint) { Format.bytes($0) })
            }
            Section2(L("按内存区域统计")) {
                switch breakdown {
                case .none:
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("正在统计…")).foregroundStyle(.secondary) }
                case .success(let b):
                    Row(L("私有内存"), Format.bytes(b.privateBytes))
                    Row(L("共享内存"), Format.bytes(b.sharedBytes))
                    Row(L("常驻合计"), Format.bytes(b.residentBytes))
                    Row(L("内存区域"), Format.count(UInt64(b.regionCount)))
                    Button(L("重新统计")) { Task { await loadBreakdown(r.pid) } }
                        .buttonStyle(SoftButtonStyle())
                case .failure(let e):
                    Row(L("私有 / 共享内存"), e.status.shortLabel)
                }
            }
            Section2(L("压缩与可清除")) {
                Row(L("被压缩内存"), Format.measured(r.activity.compressedMemory) { Format.bytes($0) })
                Row(L("可清除内存"), Format.measured(r.activity.purgeableMemory) { Format.bytes($0) })
            }
        }
    }

    // MARK: 统计

    @ViewBuilder
    private func statistics(_ r: ProcessRecord) -> some View {
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2(L("线程与调度")) {
                Row(L("线程"), Format.measured(r.threadCount) { String($0) })
                Row(L("运行中线程"), Format.measured(a.runningThreads) { String($0) })
                Row(L("上下文切换"), Format.measured(a.contextSwitches) { Format.count($0) })
                Row(L("CPU 时间"), Format.measured(r.cpuTimeTotal) { Format.cpuTime($0) })
                Row("nice", r.nice.map(String.init) ?? "—")
            }
            Section2(L("唤醒")) {
                Row(L("空闲唤醒（每秒）"), Format.measured(a.idleWakeupsRate) { Format.fixed($0, 1) })
                Row(L("空闲唤醒（累计）"), Format.measured(a.idleWakeupsTotal) { Format.count($0) })
                Row(L("中断唤醒（累计）"), Format.measured(a.interruptWakeupsTotal) { Format.count($0) })
            }
            Section2(L("内存事件")) {
                Row(L("缺页"), Format.measured(a.faults) { Format.count($0) })
                Row(L("页面调入"), Format.measured(a.pageins) { Format.count($0) })
            }
            Section2(L("消息与系统调用")) {
                Row(L("已发送 Mach 消息"), Format.measured(a.machMessagesSent) { Format.count($0) })
                Row(L("已接收 Mach 消息"), Format.measured(a.machMessagesReceived) { Format.count($0) })
                Row(L("Mach 系统调用"), Format.measured(a.machSyscalls) { Format.count($0) })
                Row(L("Unix 系统调用"), Format.measured(a.unixSyscalls) { Format.count($0) })
                Row(L("Mach 端口"), Format.measured(a.machPorts) { String($0) })
            }
            Section2(L("磁盘与网络（累计）")) {
                Row(L("读取的字节"), Format.measured(r.diskReadTotal) { Format.bytes($0) })
                Row(L("写入的字节"), Format.measured(r.diskWriteTotal) { Format.bytes($0) })
                Row(L("接收的字节"), Format.measured(a.networkReceivedTotal) { Format.bytes($0) })
                Row(L("发送的字节"), Format.measured(a.networkSentTotal) { Format.bytes($0) })
                Row(L("接收的包"), Format.measured(a.networkPacketsInTotal) { Format.count($0) })
                Row(L("发送的包"), Format.measured(a.networkPacketsOutTotal) { Format.count($0) })
                Row(L("GPU 时间"), Format.measured(a.gpuTimeTotal) { Format.cpuTime($0) })
                Row(L("累计能耗"), Format.measured(a.energyTotalJoules) { Format.energy(joules: $0) })
                Row(L("能耗分数"), Format.measured(a.powerScore) { Format.fixed($0, 1) })
            }
        }
    }

    // MARK: 文件和端口

    @ViewBuilder
    private func openFiles(_ r: ProcessRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(files.flatMap { try? $0.get() }.map { L("\($0.count) 项") } ?? L("打开的文件和端口"))
                Spacer()
                Button {
                    Task { await loadFiles(r.pid) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .help(L("刷新"))
                .accessibilityLabel(L("刷新"))
                .disabled(loadingFiles)
            }
            switch files {
            case .none:
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("正在读取…")).foregroundStyle(.secondary) }
            case .failure(let e):
                Text(e.status.shortLabel)
                    .foregroundStyle(.secondary)
            case .success(let list):
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(list) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(entry.fd)).monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                            Text(entry.kind.title)
                                .font(.system(size: 10.5))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                            Text(entry.detail.isEmpty ? "—" : entry.detail)
                                .font(.system(size: 11).monospaced())
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: 加载

    private func select(_ identity: ProcessIdentity) {
        model.inspect(identity)
    }

    private var signatureText: String {
        guard let signature else { return signaturePath == nil ? "—" : L("正在读取…") }
        if let team = signature.teamIdentifier { return L("\(signature.publisher)（\(team)）") }
        return signature.publisher
    }

    private func loadSignature(path: String?) async {
        signaturePath = path
        signature = nil
        guard let path else { return }
        let target = BundlePath.outermostAppBundle(of: path) ?? path
        let info = await Task.detached(priority: .utility) { CodeSignature.info(forPath: target) }.value
        if signaturePath == path { signature = info }
    }

    private func loadBreakdown(_ pid: Int32) async {
        breakdown = nil
        let result = await Task.detached(priority: .userInitiated) { ProcessInspection.memoryBreakdown(pid: pid) }.value
        if identity?.pid == pid { breakdown = result }
    }

    private func loadFiles(_ pid: Int32) async {
        loadingFiles = true
        files = nil
        let result = await Task.detached(priority: .userInitiated) { ProcessInspection.openFiles(pid: pid) }.value
        if identity?.pid == pid { files = result }
        loadingFiles = false
    }

    private func applyPriority(_ r: ProcessRecord) {
        let outcome = ProcessControl.setPriority(r.identity, name: r.name, currentNice: ProcessControl.currentNice(pid: r.pid) ?? r.nice, processUID: r.uid, level: priority)
        model.show(outcome.message, isError: !outcome.isSuccess)
        model.refreshNow()
    }

    private func sample(_ r: ProcessRecord) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(r.name)-\(r.pid)-sample.txt"
        panel.allowedContentTypes = [.plainText]
        panel.message = L("调用栈采样报告（文本）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sampling = true
        ProcessControl.sampleCallStacks(r.identity, name: r.name, seconds: 3, output: url) { outcome in
            Task { @MainActor in
                sampling = false
                model.show(outcome.message, isError: !outcome.isSuccess)
                if outcome.isSuccess { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }
}

// MARK: - 检查器里的小组件

private struct Section2<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .font(.system(size: 12))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

private struct Row<Value: View>: View {
    let title: String
    let value: Value

    init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            value.multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Row where Value == Text {
    init(_ title: String, _ text: String) {
        self.title = title
        self.value = Text(text).monospacedDigit()
    }
}

/// 一行小按钮（检查器里的操作）。
private struct FlowButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .buttonStyle(SoftButtonStyle())
        .controlSize(.small)
    }
}
