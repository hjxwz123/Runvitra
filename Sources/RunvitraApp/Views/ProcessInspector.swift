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
            case .overview: return "概览"
            case .memory: return "内存"
            case .statistics: return "统计"
            case .files: return "文件和端口"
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
        VStack(spacing: 0) {
            if let identity, let r = store.recordsByIdentity[identity] {
                header(r)
                Picker("", selection: $model.inspectorTab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                Divider()
                ScrollView {
                    Group {
                        switch model.inspectorTab {
                        case .overview: overview(r)
                        case .memory: memory(r)
                        case .statistics: statistics(r)
                        case .files: openFiles(r)
                        }
                    }
                    .padding(14)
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
                placeholder(title: "PID \(identity.pid) 已退出", detail: "所选进程已经不在运行。")
            } else {
                placeholder(title: "没有选中进程", detail: "在列表中选择一个进程，查看它的详细信息、内存、统计以及打开的文件和端口。")
            }
        }
    }

    private func placeholder(title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "info.circle").font(.title2).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ r: ProcessRecord) -> some View {
        HStack(spacing: 10) {
            FileIcon(path: r.executablePath, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.name).font(.headline).lineLimit(2)
                Text("PID \(String(r.pid)) · \(r.userName)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }

    // MARK: 概览

    @ViewBuilder
    private func overview(_ r: ProcessRecord) -> some View {
        let mode = settings.cpuMode
        let cores = store.logicalCores
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2("基本信息") {
                Row("父进程") {
                    Button("\(store.parentName(of: r) ?? "—")（\(String(r.parentPID))）") {
                        if let parent = store.recordsByPID[r.parentPID] { select(parent.identity) }
                    }
                    .buttonStyle(.link)
                    .disabled(store.recordsByPID[r.parentPID] == nil)
                }
                Row("进程组", a.processGroupID.map(String.init) ?? "—")
                Row("用户", "\(r.userName)（uid \(r.uid)）")
                Row("状态", r.runState.label)
                Row("种类", r.architecture.label)
                Row("启动时间", DateText.string(r.startDate))
                Row("已运行", Format.duration(Date().timeIntervalSince(r.startDate)))
                Row("发布者", signatureText)
                Row("沙盒", Format.measured(a.sandboxed) { $0 ? "是（App Sandbox）" : "否" })
                VStack(alignment: .leading, spacing: 2) {
                    Text("路径").foregroundStyle(.secondary)
                    Text(r.executablePath ?? "无权限读取（属于其他用户）")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section2("资源（逐进程）") {
                Row("CPU", Format.measured(r.cpuCorePercent) { Format.percent(mode.convert(corePercent: $0, logicalCores: cores)) })
                Row("CPU 时间", Format.measured(r.cpuTimeTotal) { Format.cpuTime($0) })
                Row("内存", Format.measured(r.memoryFootprint) { Format.bytes($0) })
                Row("线程", Format.measured(r.threadCount) { String($0) })
                Row("磁盘读取 / 写入", Format.measured(r.diskReadRate) { Format.byteRate($0) } + " / " + Format.measured(r.diskWriteRate) { Format.byteRate($0) })
                Row("网络接收 / 发送", Format.measured(a.networkReceiveRate) { Format.byteRate($0) } + " / " + Format.measured(a.networkSendRate) { Format.byteRate($0) })
                Row("GPU", Format.measured(a.gpuPercent) { Format.percent($0) })
                Row("监听端口", Format.measured(a.ports) { $0.isEmpty ? "无" : $0.listening.map(\.description).joined(separator: "\n") })
                Row("已建立的 TCP 连接", Format.measured(a.ports) { String($0.establishedTCP) })
                Row("CPU 功耗", Format.measured(a.cpuPowerMilliwatts) { Format.power(milliwatts: $0) })
                Row("阻止睡眠", Format.measured(a.sleepAssertions) { $0.isEmpty ? "否" : $0.joined(separator: "\n") })
                if !r.topFilledFields.isEmpty {
                    Note("该进程属于其他用户，Runvitra 不能直接读取。CPU、内存和线程数来自系统自带的 top 工具（它有系统授予的读取权限），是实测值；磁盘、网络速率等其余项仍显示「无权限」。")
                } else if r.hasDeniedMetrics {
                    Note("该进程属于其他用户。macOS 只允许普通用户读取自己进程的资源用量，Runvitra 不提权，因此显示为「无权限」而不是 0。")
                }
            }

            Section2("操作") {
                HStack {
                    Button("退出") { model.requestTermination(kind: .quit, rowIDs: [AppModel.rowID(for: r.identity)]) }
                    Button("强制退出…") { model.requestTermination(kind: .forceKill, rowIDs: [AppModel.rowID(for: r.identity)]) }
                    Menu("发送信号") {
                        ForEach(ProcessSignal.menuOrder) { s in
                            Button(s.title) { model.requestSignal(s, identities: [r.identity]) }
                        }
                    }
                    .fixedSize()
                }
                HStack {
                    Button(sampling ? "正在采样…" : "采样进程…") { sample(r) }
                        .disabled(sampling)
                    Button("Spindump…") { model.diagnostics.spindump(target: r, model: model) }
                        .disabled(model.diagnostics.isBusy)
                        .help("需要管理员权限：系统会请你输入密码")
                    Button("在访达中显示") { model.revealInFinder([r]) }
                        .disabled(r.executablePath == nil)
                }
                Note("「采样进程」调用系统的 /usr/bin/sample 记录 3 秒调用栈（相当于活动监视器的「对进程取样」，也是 Windows「创建转储文件」的替代），不需要管理员权限，但其他用户或启用强化运行时的进程通常会被拒绝。「Spindump」以管理员权限运行系统的 spindump，可以对任何进程取样 \(DiagnosticsController.spindumpSeconds) 秒，报告里还包含线程在等待什么。两者都不是内存转储。")
            }

            Section2("高级（与 Windows 行为不同）") {
                Picker("优先级", selection: $priority) {
                    ForEach(PriorityLevel.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                Button("应用优先级") { applyPriority(r) }
                Note("macOS 使用 nice 值，只影响调度权重，和 Windows 的优先级类不同。普通用户只能降低自己进程的优先级，提高需要管理员权限，Runvitra 不提权。")
                Divider()
                Row("分析等待链", "用 Spindump")
                Note("macOS 没有公开的等待链接口。spindump 报告会列出每个线程阻塞在哪个调用上，可以作为替代；需要管理员权限。")
                Row("效率模式", "不支持")
                Note("App Nap 与后台 QoS 由系统自动管理，没有对任意进程开关「效率模式」的公开接口。")
            }
        }
    }

    // MARK: 内存

    @ViewBuilder
    private func memory(_ r: ProcessRecord) -> some View {
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2("内存") {
                Row("内存（占用）", Format.measured(r.memoryFootprint) { Format.bytes($0) })
                Row("实际内存（常驻）", Format.measured(r.residentMemory) { Format.bytes($0) })
                Row("虚拟内存", Format.measured(a.virtualSize) { Format.bytes($0) })
                Row("峰值内存", Format.measured(a.peakFootprint) { Format.bytes($0) })
                Note("「内存」与活动监视器的「内存」列同源（phys_footprint），包含被压缩的部分。")
            }
            Section2("按内存区域统计") {
                switch breakdown {
                case .none:
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在统计…").foregroundStyle(.secondary) }
                case .success(let b):
                    Row("私有内存", Format.bytes(b.privateBytes))
                    Row("共享内存", Format.bytes(b.sharedBytes))
                    Row("常驻合计", Format.bytes(b.residentBytes))
                    Row("内存区域", Format.count(UInt64(b.regionCount)))
                    Button("重新统计") { Task { await loadBreakdown(r.pid) } }
                    Note("逐个内存区域累加常驻页面得到；共享内存包含系统共享库，会被多个进程重复计入。")
                case .failure(let e):
                    Row("私有 / 共享内存", e.status.shortLabel)
                    Note(e.status == .denied ? "只能统计当前用户自己的进程。" : e.status.explanation)
                }
            }
            Section2("压缩与可清除") {
                Row("被压缩内存", Format.measured(r.activity.compressedMemory) { Format.bytes($0) })
                Row("可清除内存", Format.measured(r.activity.purgeableMemory) { Format.bytes($0) })
                Note("来自系统自带的 top 工具（CMPRS、PURG 列）：top 有系统授予的读取权限，所以其他用户的进程也能读到。数据约每 2 秒更新一次。")
            }
        }
    }

    // MARK: 统计

    @ViewBuilder
    private func statistics(_ r: ProcessRecord) -> some View {
        let a = r.activity
        VStack(alignment: .leading, spacing: 14) {
            Section2("线程与调度") {
                Row("线程", Format.measured(r.threadCount) { String($0) })
                Row("运行中线程", Format.measured(a.runningThreads) { String($0) })
                Row("上下文切换", Format.measured(a.contextSwitches) { Format.count($0) })
                Row("CPU 时间", Format.measured(r.cpuTimeTotal) { Format.cpuTime($0) })
                Row("nice", r.nice.map(String.init) ?? "—")
            }
            Section2("唤醒") {
                Row("空闲唤醒（每秒）", Format.measured(a.idleWakeupsRate) { Format.fixed($0, 1) })
                Row("空闲唤醒（累计）", Format.measured(a.idleWakeupsTotal) { Format.count($0) })
                Row("中断唤醒（累计）", Format.measured(a.interruptWakeupsTotal) { Format.count($0) })
            }
            Section2("内存事件") {
                Row("缺页", Format.measured(a.faults) { Format.count($0) })
                Row("页面调入", Format.measured(a.pageins) { Format.count($0) })
            }
            Section2("消息与系统调用") {
                Row("已发送 Mach 消息", Format.measured(a.machMessagesSent) { Format.count($0) })
                Row("已接收 Mach 消息", Format.measured(a.machMessagesReceived) { Format.count($0) })
                Row("Mach 系统调用", Format.measured(a.machSyscalls) { Format.count($0) })
                Row("Unix 系统调用", Format.measured(a.unixSyscalls) { Format.count($0) })
                Row("Mach 端口", Format.measured(a.machPorts) { String($0) })
                Note("Mach 端口数来自系统自带的 top 工具（#PORTS 列），约每 2 秒更新一次。")
            }
            Section2("磁盘与网络（累计）") {
                Row("读取的字节", Format.measured(r.diskReadTotal) { Format.bytes($0) })
                Row("写入的字节", Format.measured(r.diskWriteTotal) { Format.bytes($0) })
                Row("接收的字节", Format.measured(a.networkReceivedTotal) { Format.bytes($0) })
                Row("发送的字节", Format.measured(a.networkSentTotal) { Format.bytes($0) })
                Row("接收的包", Format.measured(a.networkPacketsInTotal) { Format.count($0) })
                Row("发送的包", Format.measured(a.networkPacketsOutTotal) { Format.count($0) })
                Row("GPU 时间", Format.measured(a.gpuTimeTotal) { Format.cpuTime($0) })
                Row("累计能耗", Format.measured(a.energyTotalJoules) { Format.energy(joules: $0) })
                Row("能耗分数（top）", Format.measured(a.powerScore) { Format.fixed($0, 1) })
                Note("网络字节数和包数自 Runvitra 开始监测起计算（来自系统 nettop 工具）；磁盘字节数自进程启动起计算。能耗分数是 top 报告的相对值，Apple 没有公开它与活动监视器「能耗影响」的关系。")
            }
        }
    }

    // MARK: 文件和端口

    @ViewBuilder
    private func openFiles(_ r: ProcessRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("打开的文件和端口").font(.headline)
                Spacer()
                Button {
                    Task { await loadFiles(r.pid) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(loadingFiles)
            }
            switch files {
            case .none:
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在读取…").foregroundStyle(.secondary) }
            case .failure(let e):
                Text(e.status == .denied ? "无权限：只能列出当前用户自己的进程打开的文件。" : e.status.explanation)
                    .foregroundStyle(.secondary)
            case .success(let list):
                Text("\(list.count) 项").font(.caption).foregroundStyle(.secondary)
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(list) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(entry.fd)).monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                            Text(entry.kind.title)
                                .font(.caption)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                            Text(entry.detail.isEmpty ? "—" : entry.detail)
                                .font(.caption.monospaced())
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
        if model.page == .activity {
            model.activitySelection = [identity]
        } else {
            model.detailsSelection = [identity]
        }
    }

    private var signatureText: String {
        guard let signature else { return signaturePath == nil ? "—" : "正在读取…" }
        if let team = signature.teamIdentifier { return "\(signature.publisher)（\(team)）" }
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
        panel.message = "调用栈采样报告（文本）"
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
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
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

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
