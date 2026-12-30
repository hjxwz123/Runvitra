import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

// 进程表（AppKit）。SwiftUI Table 每次刷新都要比较全部几百行，进程页的大部分 CPU 花在这里；
// NSTableView 只为看得见的行建单元格，刷新时就地更新这些单元格，内容没变的单元格不重绘。

// MARK: - 单元格内容

/// 一个单元格显示的内容。与上次相同时不重绘。
enum ProcCellContent: Equatable {
    case empty
    case metric(MetricDisplay, bar: NSColor?)
    case text(String, ProcTextStyle)
    case ports(PortsDisplay)
    case trend([UInt8])
}

struct ProcTextStyle: Equatable {
    var secondary = false
    var monospaced = false
    var alignment: NSTextAlignment = .left
    var middleTruncation = false
}

struct ProcColumnSpec {
    let id: String
    let title: String
    /// 第一次点按表头时的排序（指标列从大到小，文字列从 A 到 Z）。
    let sort: ProcSort
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let maxWidth: CGFloat
    let alignRight: Bool
    let content: (ProcRow, Bool) -> ProcCellContent
}

/// 每个透镜的列：顺序、显示哪些、用户调整过的宽度。
struct ProcColumnLayout: Codable, Equatable {
    var order: [String]
    var visible: [String]
    var widths: [String: Double]

    static func defaults(for lens: ProcessLens) -> ProcColumnLayout {
        ProcColumnLayout(order: ProcColumns.all, visible: ProcColumns.all.filter { lens.defaultColumns.contains($0) }, widths: [:])
    }
}

extension ProcColumns {
    static func specs() -> [ProcColumnSpec] {
        typealias S = ProcColumnSpec
        func metric(_ id: String, _ title: String, _ key: ProcessSortKey, _ w: (CGFloat, CGFloat, CGFloat), bar: Color? = nil,
                    _ value: @escaping (ProcRow) -> MetricDisplay) -> S {
            let color = bar.map { NSColor($0) }
            return S(id: id, title: title, sort: ProcSort(key, order: .reverse), minWidth: w.0, idealWidth: w.1, maxWidth: w.2, alignRight: true) { row, heat in
                row.isSection ? .empty : .metric(value(row), bar: heat ? color : nil)
            }
        }
        func text(_ id: String, _ title: String, _ key: ProcessSortKey, _ w: (CGFloat, CGFloat, CGFloat), _ style: ProcTextStyle = ProcTextStyle(),
                  _ value: @escaping (ProcRow) -> String) -> S {
            S(id: id, title: title, sort: ProcSort(key), minWidth: w.0, idealWidth: w.1, maxWidth: w.2, alignRight: style.alignment == .right) { row, _ in
                row.isSection ? .empty : .text(value(row), style)
            }
        }
        let secondary = ProcTextStyle(secondary: true)
        let number = ProcTextStyle(secondary: false, monospaced: true, alignment: .right)
        return [
            S(id: "name", title: L("名称"), sort: ProcSort(.name), minWidth: 130, idealWidth: 190, maxWidth: 10_000, alignRight: false) { _, _ in .empty },
            S(id: "trend", title: L("趋势"), sort: ProcSort(.cpu, order: .reverse, column: "trend"), minWidth: 44, idealWidth: 53, maxWidth: 90, alignRight: false) { row, _ in
                .trend(row.trend)
            },
            metric("cpu", "CPU", .cpu, (54, 60, 100), bar: Theme.cpu) { $0.cpu },
            metric("cpuTime", L("CPU 时间"), .cpuTime, (64, 70, 120)) { $0.cpuTime },
            metric("threads", L("线程"), .threads, (40, 46, 80)) { $0.threads },
            metric("wakeups", L("空闲唤醒"), .idleWakeups, (54, 62, 100)) { $0.wakeups },
            metric("memory", L("内存"), .memory, (64, 76, 130), bar: Theme.memory) { $0.memory },
            metric("compressed", L("被压缩"), .compressedMemory, (60, 70, 130)) { $0.compressed },
            metric("realMemory", L("实际内存"), .realMemory, (64, 76, 130)) { $0.realMemory },
            metric("peakMemory", L("峰值内存"), .peakMemory, (64, 76, 130)) { $0.peakMemory },
            metric("purgeable", L("可清除"), .purgeableMemory, (56, 67, 130)) { $0.purgeable },
            metric("machPorts", L("Mach 端口"), .machPorts, (50, 63, 100)) { $0.machPorts },
            metric("runningThreads", L("运行中线程"), .runningThreads, (56, 67, 110)) { $0.runningThreads },
            metric("powerScore", L("能耗分数"), .powerScore, (56, 63, 110)) { $0.powerScore },
            metric("power", L("CPU 功耗"), .power, (78, 84, 130)) { $0.power },
            metric("energy", L("累计能耗"), .energy, (108, 112, 130)) { $0.energy },
            metric("sleep", L("阻止睡眠"), .preventingSleep, (56, 62, 100)) { $0.sleep },
            metric("sandbox", L("沙盒"), .sandbox, (40, 46, 80)) { $0.sandbox },
            metric("windowed", L("窗口"), .windowed, (40, 46, 80)) { $0.windowed },
            metric("diskRate", L("磁盘"), .disk, (64, 76, 130), bar: Theme.diskRead) { $0.diskRate },
            metric("readRate", L("读取速率"), .diskRead, (70, 79, 130), bar: Theme.diskRead) { $0.readRate },
            metric("writeRate", L("写入速率"), .diskWrite, (70, 79, 130), bar: Theme.diskWrite) { $0.writeRate },
            metric("readTotal", L("读取的字节"), .diskReadTotal, (76, 84, 140)) { $0.readTotal },
            metric("writeTotal", L("写入的字节"), .diskWriteTotal, (76, 84, 140)) { $0.writeTotal },
            metric("netRate", L("网络"), .network, (64, 74, 130), bar: Theme.netReceive) { $0.netRate },
            metric("sendRate", L("发送速率"), .networkSend, (70, 79, 130)) { $0.sendRate },
            metric("recvRate", L("接收速率"), .networkReceive, (70, 79, 130)) { $0.recvRate },
            metric("sentTotal", L("发送的字节"), .networkSentTotal, (76, 84, 140)) { $0.sentTotal },
            metric("recvTotal", L("接收的字节"), .networkReceivedTotal, (76, 84, 140)) { $0.recvTotal },
            metric("packetsOut", L("发送的包"), .packetsOut, (64, 70, 130)) { $0.packetsOut },
            metric("packetsIn", L("接收的包"), .packetsIn, (64, 70, 130)) { $0.packetsIn },
            metric("gpu", "GPU", .gpu, (50, 55, 100)) { $0.gpu },
            metric("gpuTime", L("GPU 时间"), .gpuTime, (60, 67, 120)) { $0.gpuTime },
            text("kind", L("种类"), .architecture, (50, 62, 120), secondary) { $0.kindText },
            S(id: "ports", title: L("端口"), sort: ProcSort(.ports), minWidth: 56, idealWidth: 97, maxWidth: 260, alignRight: false) { row, _ in
                row.isSection ? .empty : .ports(row.ports)
            },
            text("pid", "PID", .pid, (44, 51, 90), ProcTextStyle(secondary: true, monospaced: true, alignment: .right)) { $0.pidText },
            text("user", L("用户"), .user, (56, 77, 160)) { $0.user },
            text("ppid", L("父进程"), .parentPID, (80, 123, 220), secondary) { $0.parentText },
            text("pgid", L("进程组"), .processGroup, (44, 53, 90), number) { $0.primary?.activity.processGroupID.map { String($0) } ?? "" },
            text("nice", "nice", .nice, (36, 39, 70), number) { $0.primary?.nice.map { String($0) } ?? "" },
            text("status", L("状态"), .status, (50, 56, 100), secondary) { $0.statusText },
            text("start", L("启动时间"), .startTime, (90, 123, 200), ProcTextStyle(secondary: true, monospaced: true)) { row in
                row.primary.map { DateText.string($0.startDate) } ?? ""
            },
            text("path", L("路径"), .path, (120, 229, 10_000), ProcTextStyle(secondary: true, middleTruncation: true)) { row in
                row.path.isEmpty ? L("无权限") : row.path
            },
        ]
    }
}

// MARK: - SwiftUI 包装

struct ProcessTable: NSViewRepresentable {
    let rows: [ProcRow]
    let rowRevision: UUID
    let model: AppModel
    let lens: ProcessLens
    let layout: ProcessLayout
    let heat: Bool
    let resetToken: Int
    let selection: Set<String>
    let selectedIndexes: IndexSet
    @Binding var sort: ProcSort

    func makeCoordinator() -> ProcessTableController { ProcessTableController(model: model) }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let controller = context.coordinator
        let binding = $sort
        controller.onSort = { binding.wrappedValue = $0 }
        controller.update(rows: rows, revision: rowRevision, lens: lens, layout: layout, heat: heat, resetToken: resetToken,
                          sort: sort, selection: selection, selectedIndexes: selectedIndexes)
    }
}

// MARK: - 控制器

@MainActor
final class ProcessTableController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    let model: AppModel
    let scrollView = ProcScrollView()
    let tableView = ProcTableView()
    var onSort: (ProcSort) -> Void = { _ in }

    private let specs: [ProcColumnSpec]
    private let specIndex: [String: Int]
    private var rows: [ProcRow] = []
    private var rowRevision: UUID?
    private var layout: ProcessLayout?
    private var lens: ProcessLens?
    private var resetToken = 0
    private var heat = true
    /// 每列想要的宽度（默认宽度或用户拖动调整过的宽度）；实际宽度由 fitColumns 按表格宽度算出。
    private var preferredWidths: [String: CGFloat] = [:]
    private var sort: ProcSort?
    /// 表格最近一次显示或报告的选择；外部改变选择（检查器、搜索跳转）时滚动到选中的行。
    private var knownSelection: Set<String> = []
    private var applying = false
    private var applyingColumns = false
    private var columnFitScheduled = false
    private var pendingColumnFit: DispatchWorkItem?
    private let rowMenu = NSMenu()
    private let headerMenu = NSMenu()

    init(model: AppModel) {
        self.model = model
        let specs = ProcColumns.specs()
        self.specs = specs
        specIndex = Dictionary(uniqueKeysWithValues: specs.enumerated().map { ($1.id, $0) })
        super.init()
        configureTable()
    }

    private func configureTable() {
        let tv = tableView
        tv.style = .plain
        tv.rowHeight = 24
        tv.rowSizeStyle = .custom
        tv.intercellSpacing = NSSize(width: 6, height: 0)
        tv.backgroundColor = .clear
        tv.gridStyleMask = []
        tv.selectionHighlightStyle = .regular
        tv.allowsMultipleSelection = true
        tv.allowsEmptySelection = true
        tv.allowsColumnReordering = true
        tv.allowsColumnResizing = true
        tv.allowsTypeSelect = true
        tv.floatsGroupRows = true
        // 列宽由 fitColumns 自己分配：名称（和路径）列吸收多余的宽度，窗口变窄时其他列先缩到最小宽度。
        tv.columnAutoresizingStyle = .noColumnAutoresizing
        tv.usesAutomaticRowHeights = false
        tv.focusRingType = .none
        tv.dataSource = self
        tv.delegate = self
        tv.target = self
        tv.doubleAction = #selector(doubleClicked)
        tv.controller = self

        let initial = Set(loadLayout(model.processLens).visible).union(["name"])
        for spec in specs {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            col.title = spec.title
            col.minWidth = spec.minWidth
            col.maxWidth = spec.maxWidth
            col.width = spec.idealWidth
            col.resizingMask = [.autoresizingMask, .userResizingMask]
            col.headerCell.alignment = spec.alignRight ? .right : .left
            col.headerCell.lineBreakMode = .byTruncatingTail
            col.isHidden = !initial.contains(spec.id)
            tv.addTableColumn(col)
        }

        rowMenu.delegate = self
        rowMenu.autoenablesItems = false
        tv.menu = rowMenu
        headerMenu.delegate = self
        headerMenu.autoenablesItems = false
        tv.headerView?.menu = headerMenu

        scrollView.onWidthChange = { [weak self] in self?.scheduleColumnFit() }
        scrollView.documentView = tv
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        // 窗口的标题栏是透明的：不让滚动视图自己为标题栏留出空白。
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
    }

    // MARK: 更新

    func update(rows new: [ProcRow], revision: UUID, lens: ProcessLens, layout: ProcessLayout, heat: Bool, resetToken: Int,
                sort: ProcSort?, selection: Set<String>, selectedIndexes: IndexSet) {
        RenderCounter.measure("tableUpdate") {
            let columnsChanged = lens != self.lens || resetToken != self.resetToken
            if columnsChanged {
                self.lens = lens
                self.resetToken = resetToken
                applyColumnLayout(loadLayout(lens))
                tableView.setAccessibilityLabel(L("进程列表，\(lens.title)"))
            }
            if sort != self.sort {
                self.sort = sort
                updateSortIndicators()
            }
            let rowsChanged = rowRevision != revision
            let structural = layout != self.layout || (rowsChanged && (new.count != rows.count
                || zip(new, rows).contains { $0.isSection != $1.isSection }))
            let refreshCells = rowsChanged || columnsChanged || self.heat != heat
            self.layout = layout
            self.heat = heat
            rowRevision = revision
            rows = new
            applying = true
            if structural {
                tableView.reloadData()
            } else if refreshCells {
                refreshVisibleCells()
            }
            applySelection(selection, indexes: selectedIndexes)
            applying = false
        }
    }

    /// 行数和分段位置没变时，就地更新看得见的单元格（不重建视图）。
    private func refreshVisibleCells() {
        let range = tableView.rows(in: tableView.visibleRect)
        guard range.length > 0 else { return }
        let columns = tableView.tableColumns
        for r in range.location..<min(range.location + range.length, rows.count) {
            let row = rows[r]
            if row.isSection {
                (tableView.rowView(atRow: r, makeIfNecessary: false)?.view(atColumn: 0) as? SectionCellView)?.title = row.name
                continue
            }
            for (c, column) in columns.enumerated() where !column.isHidden {
                if let view = tableView.view(atColumn: c, row: r, makeIfNecessary: false) {
                    configure(view, column: column, row: row)
                }
            }
        }
    }

    private func configure(_ view: NSView, column: NSTableColumn, row: ProcRow) {
        guard let i = specIndex[column.identifier.rawValue] else { return }
        if let name = view as? NameCellView {
            name.configure(row, layout: layout ?? .grouped)
        } else if let cell = view as? ProcCellView {
            cell.content = specs[i].content(row, heat)
        }
    }

    private func applySelection(_ ids: Set<String>, indexes: IndexSet) {
        let visible = indexes.count == ids.count ? ids : Set(indexes.map { rows[$0].id })
        let external = visible != knownSelection
        knownSelection = visible
        if visible != ids {
            // updateNSView 中不能发布变化；下一轮只清理这一版丢失的行，不覆盖之后的点选或跳转。
            let revision = rowRevision
            DispatchQueue.main.async { [weak self] in
                guard let self, self.rowRevision == revision, self.model.processSelection == ids else { return }
                self.model.processSelection = visible
            }
        }
        if indexes != tableView.selectedRowIndexes {
            tableView.selectRowIndexes(indexes, byExtendingSelection: false)
        }
        if external, let first = indexes.first { scrollIntoView(first) }
    }

    /// 把一行滚到看得见的位置，并在上方留出浮动分段标题的高度，不被它挡住。
    private func scrollIntoView(_ row: Int) {
        let rect = tableView.rect(ofRow: row)
        let margin: CGFloat = layout == .grouped ? Self.sectionHeight : 0
        tableView.scrollToVisible(NSRect(x: rect.minX, y: rect.minY - margin, width: 1, height: rect.height + margin))
    }

    static let rowHeight: CGFloat = 24
    static let sectionHeight: CGFloat = 28

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        row < rows.count && rows[row].isSection ? Self.sectionHeight : Self.rowHeight
    }

    // MARK: 列

    private func layoutKey(_ lens: ProcessLens) -> String { SettingsKeys.lensColumnsPrefix + lens.rawValue }

    private func loadLayout(_ lens: ProcessLens) -> ProcColumnLayout {
        guard let data = UserDefaults.standard.data(forKey: layoutKey(lens)),
              let saved = try? JSONDecoder().decode(ProcColumnLayout.self, from: data) else { return .defaults(for: lens) }
        return saved
    }

    private func currentLayout() -> ProcColumnLayout {
        let columns = tableView.tableColumns
        var widths: [String: Double] = [:]
        for c in columns where !c.isHidden {
            if let w = preferredWidths[c.identifier.rawValue] { widths[c.identifier.rawValue] = Double(w) }
        }
        return ProcColumnLayout(order: columns.map(\.identifier.rawValue),
                                visible: columns.filter { !$0.isHidden }.map(\.identifier.rawValue),
                                widths: widths)
    }

    private func saveLayoutSoon() {
        guard !applyingColumns else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(saveLayoutNow), object: nil)
        perform(#selector(saveLayoutNow), with: nil, afterDelay: 0.4)
    }

    @objc private func saveLayoutNow() {
        guard let lens, let data = try? JSONEncoder().encode(currentLayout()) else { return }
        UserDefaults.standard.set(data, forKey: layoutKey(lens))
    }

    private func applyColumnLayout(_ layout: ProcColumnLayout) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(saveLayoutNow), object: nil)
        applyingColumns = true
        defer { applyingColumns = false }
        var order = layout.order.filter { specIndex[$0] != nil }
        for id in ProcColumns.all where !order.contains(id) { order.append(id) }
        for (target, id) in order.enumerated() {
            let current = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
            if current >= 0 && current != target { tableView.moveColumn(current, toColumn: target) }
        }
        let visible = Set(layout.visible).union(["name"])
        preferredWidths = [:]
        for column in tableView.tableColumns {
            let id = column.identifier.rawValue
            let hidden = !visible.contains(id)
            if column.isHidden != hidden { column.isHidden = hidden }
            if let w = layout.widths[id], id != "name", id != "path" { preferredWidths[id] = CGFloat(w) }
        }
        fitColumns()
    }

    private func preferredWidth(_ spec: ProcColumnSpec) -> CGFloat {
        min(spec.maxWidth, max(spec.minWidth, preferredWidths[spec.id] ?? spec.idealWidth))
    }

    private func scheduleColumnFit() {
        pendingColumnFit?.cancel()
        pendingColumnFit = nil
        // 原生侧栏动画会连续改变内容宽度。把调整列宽留到宽度稳定后，避免每帧重排可见的单元格。
        if scrollView.window?.inLiveResize != true {
            let fit = DispatchWorkItem { [weak self] in
                self?.pendingColumnFit = nil
                self?.fitColumns()
            }
            pendingColumnFit = fit
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80), execute: fit)
            return
        }
        // 拖动窗口时保持列宽跟随，合并同一轮布局中的变化，并避开 tile() 内嵌套布局。
        guard !columnFitScheduled else { return }
        columnFitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.columnFitScheduled = false
            self.fitColumns()
        }
    }

    /// 按表格当前宽度分配列宽：各列先取想要的宽度；有富余时给名称和路径列，不够时按比例缩到最小宽度，
    /// 再不够才出现横向滚动条。
    private func fitColumns() {
        let available = scrollView.contentView.bounds.width
        guard available > 0 else { return }
        let columns = tableView.tableColumns.filter { !$0.isHidden }
        let specsShown = columns.compactMap { specIndex[$0.identifier.rawValue].map { specs[$0] } }
        guard specsShown.count == columns.count, !columns.isEmpty else { return }
        let target = available - tableView.intercellSpacing.width * CGFloat(columns.count) - 1
        var widths = specsShown.map(preferredWidth)
        let total = widths.reduce(0, +)
        if total < target {
            let flexible = specsShown.indices.filter { specsShown[$0].id == "name" || specsShown[$0].id == "path" }
            let extra = (target - total) / CGFloat(max(1, flexible.count))
            for i in flexible { widths[i] += extra }
        } else if total > target {
            let room = zip(widths, specsShown).map { $0 - $1.minWidth }.reduce(0, +)
            let ratio = room > 0 ? min(1, (total - target) / room) : 0
            for i in widths.indices { widths[i] -= (widths[i] - specsShown[i].minWidth) * ratio }
        }
        applyingColumns = true
        for (column, width) in zip(columns, widths) where abs(column.width - width) > 0.5 { column.width = width }
        applyingColumns = false
    }

    private func setColumn(_ id: String, visible: Bool) {
        guard let column = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)) else { return }
        column.isHidden = !visible
        fitColumns()
        saveLayoutSoon()
        if visible { refreshVisibleCells() }
    }

    func tableViewColumnDidMove(_ notification: Notification) { saveLayoutSoon() }

    func tableViewColumnDidResize(_ notification: Notification) {
        // 只记住用户拖动表头调整的宽度（名称和路径列的宽度由表格宽度决定）。
        guard !applyingColumns, let header = tableView.headerView, header.resizedColumn >= 0,
              let column = (notification.userInfo?["NSTableColumn"] as? NSTableColumn) else { return }
        let id = column.identifier.rawValue
        guard id != "name", id != "path" else { return }
        preferredWidths[id] = column.width
        saveLayoutSoon()
    }

    // MARK: 排序

    /// 显示排序箭头的列：「趋势」与「CPU」共用排序键，用 column 区分。
    private func activeSortColumn() -> String? {
        guard let sort else { return nil }
        if !sort.column.isEmpty { return sort.column }
        return specs.first { $0.sort.key == sort.key && $0.sort.column.isEmpty }?.id
    }

    private func updateSortIndicators() {
        let active = activeSortColumn()
        let image = NSImage(named: sort?.order == .forward ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator")
        for column in tableView.tableColumns {
            let indicator = column.identifier.rawValue == active ? image : nil
            if tableView.indicatorImage(in: column) !== indicator { tableView.setIndicatorImage(indicator, in: column) }
        }
        tableView.headerView?.needsDisplay = true
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard let spec = specIndex[tableColumn.identifier.rawValue].map({ specs[$0] }) else { return }
        var next = spec.sort
        if activeSortColumn() == spec.id, let sort {
            next.order = sort.order == .forward ? .reverse : .forward
        }
        onSort(next)
    }

    // MARK: 数据源与代理

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        row < rows.count && rows[row].isSection
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count else { return nil }
        let item = rows[row]
        guard let tableColumn else {
            let view = tableView.makeView(withIdentifier: SectionCellView.reuseID, owner: nil) as? SectionCellView ?? SectionCellView()
            view.title = item.name
            return view
        }
        if item.isSection { return nil }
        let view: NSView
        if tableColumn.identifier.rawValue == "name" {
            view = tableView.makeView(withIdentifier: NameCellView.reuseID, owner: nil) as? NameCellView ?? NameCellView(controller: self)
        } else {
            view = tableView.makeView(withIdentifier: ProcCellView.reuseID, owner: nil) as? ProcCellView ?? ProcCellView()
        }
        configure(view, column: tableColumn, row: item)
        return view
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.makeView(withIdentifier: ProcRowView.reuseID, owner: nil) as? ProcRowView ?? ProcRowView()
    }

    func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
        proposed.filteredIndexSet { $0 < rows.count && !rows[$0].isSection }
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        row < rows.count && !rows[row].isSection ? rows[row].name : nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !applying else { return }
        let ids = Set(tableView.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].id : nil })
        knownSelection = ids
        if model.processSelection != ids { model.processSelection = ids }
    }

    // MARK: 操作

    func isSection(_ row: Int) -> Bool { row >= 0 && row < rows.count && rows[row].isSection }

    /// 第 index 行（自检用）。
    func row(at index: Int) -> ProcRow? { index >= 0 && index < rows.count ? rows[index] : nil }

    func toggle(row index: Int) {
        guard index >= 0, index < rows.count else { return }
        switch rows[index].kind {
        case .group(let g):
            let id = g.expansionID
            if model.expandedGroups.contains(id) { model.expandedGroups.remove(id) } else { model.expandedGroups.insert(id) }
        case .process(let r):
            if model.collapsedTree.contains(r.identity) { model.collapsedTree.remove(r.identity) } else { model.collapsedTree.insert(r.identity) }
        case .section:
            break
        }
    }

    /// 左右方向键收起 / 展开选中的一行；不适用时交给表格处理。
    func expandSelection(_ expand: Bool) -> Bool {
        guard tableView.selectedRowIndexes.count == 1, let index = tableView.selectedRowIndexes.first, index < rows.count else { return false }
        let row = rows[index]
        guard row.childCount > 0, row.isExpanded != expand else { return false }
        toggle(row: index)
        return true
    }

    func inspectSelection() {
        if let first = tableView.selectedRowIndexes.first, let item = row(at: first)?.item { model.inspect(item) }
    }

    func deleteSelection() {
        let ids = Set(tableView.selectedRowIndexes.compactMap { row(at: $0)?.id })
        guard !ids.isEmpty, ids == model.processSelection else { return }
        model.showStopDialog = true
    }

    @objc private func doubleClicked() {
        if let item = row(at: tableView.clickedRow)?.item { model.inspect(item) }
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === headerMenu { buildHeaderMenu(menu) } else { buildRowMenu(menu) }
    }

    private func buildHeaderMenu(_ menu: NSMenu) {
        for column in tableView.tableColumns.sorted(by: { (specIndex[$0.identifier.rawValue] ?? 0) < (specIndex[$1.identifier.rawValue] ?? 0) }) {
            let id = column.identifier.rawValue
            guard id != "name", let spec = specIndex[id].map({ specs[$0] }) else { continue }
            let hidden = column.isHidden
            let item = ActionMenuItem(spec.title) { [weak self] in self?.setColumn(id, visible: hidden) }
            item.state = hidden ? .off : .on
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("恢复默认列")) { [weak self] in self?.model.resetLensColumns() })
    }

    private func buildRowMenu(_ menu: NSMenu) {
        let clicked = tableView.clickedRow
        guard clicked >= 0, clicked < rows.count, !rows[clicked].isSection else { return }
        let selected = tableView.selectedRowIndexes
        // 菜单跟踪期间表格仍可刷新、重排。冻结实际点到的行，尤其不能在点击命令时重新查组。
        let indexes = selected.contains(clicked) ? selected : IndexSet(integer: clicked)
        let items = indexes.compactMap { row(at: $0)?.item }
        let model = self.model
        let records = items.compactMap(\.primary)
        let usable = !records.isEmpty

        menu.addItem(ActionMenuItem(L("检查"), enabled: records.count == 1) { if let item = items.first { model.inspect(item) } })
        menu.addItem(.separator())
        let identities = Set(items.compactMap { $0.controlTarget?.identity })
        menu.addItem(ActionMenuItem(L("退出"), enabled: !identities.isEmpty) { model.requestTermination(kind: .quit, items: items) })
        menu.addItem(ActionMenuItem(L("强制退出…"), enabled: !identities.isEmpty) { model.requestTermination(kind: .forceKill, items: items) })
        let signals = NSMenu()
        signals.autoenablesItems = false
        for s in ProcessSignal.menuOrder {
            signals.addItem(ActionMenuItem(s.title) { model.requestSignal(s, identities: identities) })
        }
        let signalItem = NSMenuItem(title: L("发送信号"), action: nil, keyEquivalent: "")
        signalItem.submenu = signals
        signalItem.isEnabled = !identities.isEmpty
        menu.addItem(signalItem)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("在访达中显示"), enabled: usable) { model.revealInFinder(records) })
        menu.addItem(ActionMenuItem(L("只显示所选进程"), enabled: usable) {
            model.processSelection = Set(items.map(\.id))
            model.processFilter = .selected
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(L("拷贝名称"), enabled: usable) { model.copyToPasteboard(records.map(\.name).joined(separator: "\n")) })
        menu.addItem(ActionMenuItem(L("拷贝 PID"), enabled: usable) { model.copyToPasteboard(records.map { String($0.pid) }.joined(separator: "\n")) })
        menu.addItem(ActionMenuItem(L("拷贝路径"), enabled: !records.allSatisfy { $0.executablePath == nil }) {
            model.copyToPasteboard(records.compactMap(\.executablePath).joined(separator: "\n"))
        })
        menu.addItem(ActionMenuItem(L("拷贝端口"), enabled: !records.allSatisfy { $0.activity.ports.value?.isEmpty ?? true }) {
            model.copyToPasteboard(records.compactMap { r in
                r.activity.ports.value.flatMap { $0.isEmpty ? nil : L("\(r.name) (\(r.pid))：\($0.summary)") }
            }.joined(separator: "\n"))
        })
    }
}

/// 带闭包的菜单项。
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, enabled: Bool = true, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { handler() }
}

// MARK: - 表格视图

final class ProcTableView: NSTableView {
    weak var controller: ProcessTableController?

    private static let stripe = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.032) : NSColor(white: 0, alpha: 0.026)
    }

    /// 隔行底色（分段标题行除外）。系统的隔行配色会盖住卡片的底色，这里自己画。
    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        let range = rows(in: clipRect)
        guard range.length > 0 else { return }
        Self.stripe.setFill()
        for r in range.location..<(range.location + range.length) where r % 2 == 1 && controller?.isSection(r) != true {
            rect(ofRow: r).intersection(clipRect).fill(using: .sourceOver)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: controller?.inspectSelection()
        case 51, 117: controller?.deleteSelection()
        case 123: if controller?.expandSelection(false) != true { super.keyDown(with: event) }
        case 124: if controller?.expandSelection(true) != true { super.keyDown(with: event) }
        default: super.keyDown(with: event)
        }
    }
}

/// 宽度变化时通知控制器重新分配列宽。
final class ProcScrollView: NSScrollView {
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = -1

    override func tile() {
        super.tile()
        let width = contentView.bounds.width
        if abs(width - lastWidth) > 0.5 {
            lastWidth = width
            onWidthChange?()
        }
    }
}

final class ProcRowView: NSTableRowView {
    static let reuseID = NSUserInterfaceItemIdentifier("proc.row")

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func drawBackground(in dirtyRect: NSRect) {
        // 分段标题浮在顶端时铺上卡片底色，下面的行不会透出来。
        guard isGroupRowStyle, isFloating else { return }
        Theme.surfaceNSColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = isEmphasized ? AccentChoice.current.nsColor(dark: dark) : NSColor.unemphasizedSelectedContentBackgroundColor
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    override var isEmphasized: Bool {
        didSet { if isSelected { needsDisplay = true } }
    }
}

// MARK: - 单元格

enum CellStyle {
    static let name = NSFont.systemFont(ofSize: 12.5)
    static let metric = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    static let status = NSFont.systemFont(ofSize: 11)
    static let text = NSFont.systemFont(ofSize: 12)
    static let textMono = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    static let portLabel = NSFont.systemFont(ofSize: 10, weight: .semibold)
    static let section = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    static let badge = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    static let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))

    static func paragraph(_ alignment: NSTextAlignment, _ mode: NSLineBreakMode) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        p.lineBreakMode = mode
        return p
    }

    /// 在 rect 里垂直居中画一行字。
    static func draw(_ string: NSAttributedString, in rect: NSRect) {
        let height = ceil(string.size().height)
        string.draw(in: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height))
    }
}

/// 指标、文字、端口和趋势单元格：自己画，内容不变时不重绘。
final class ProcCellView: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("proc.cell")

    var content: ProcCellContent = .empty {
        didSet {
            guard content != oldValue else { return }
            needsDisplay = true
            updateAccessibility()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if backgroundStyle != oldValue { needsDisplay = true } }
    }

    private var emphasized: Bool { backgroundStyle == .emphasized }

    private func updateAccessibility() {
        var tip: String?
        switch content {
        case .empty, .trend:
            setAccessibilityElement(false)
        case .metric(let m, _):
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(m.accessibility)
            if m.status != .measured { tip = m.help }
        case .text(let s, let style):
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(s)
            if style.middleTruncation { tip = s }
        case .ports(let p):
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(p.accessibility)
            tip = p.help
        }
        if toolTip != tip { toolTip = tip }
    }

    override func draw(_ dirtyRect: NSRect) {
        RenderCounter.hit("表格单元格")
        switch content {
        case .empty: break
        case .metric(let m, let bar): drawMetric(m, bar: bar)
        case .text(let s, let style): drawText(s, style)
        case .ports(let p): drawPorts(p)
        case .trend(let values): drawTrend(values)
        }
    }

    private func drawMetric(_ m: MetricDisplay, bar: NSColor?) {
        guard m.status == .measured else {
            drawStatus(m.status, alignment: .right)
            return
        }
        if let bar, m.heat > 0.01 {
            // 数据条：单元格底部一条细线，从右往左按用量占比伸长。
            let heat = CGFloat(m.heat)
            let width = (bounds.width - 8) * max(0.06, heat)
            let rect = NSRect(x: bounds.maxX - 4 - width, y: bounds.height - 5, width: width, height: 2.5)
            (emphasized ? NSColor.white.withAlphaComponent(0.7) : bar.withAlphaComponent(0.45 + heat * 0.45)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.25, yRadius: 1.25).fill()
        }
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let string = NSAttributedString(string: m.text, attributes: [
            .font: CellStyle.metric,
            .foregroundColor: color,
            .paragraphStyle: CellStyle.paragraph(.right, .byTruncatingTail),
        ])
        CellStyle.draw(string, in: bounds.insetBy(dx: 4, dy: 0))
    }

    /// 读不到的值：不支持「—」，无权限画一把小锁，等待采样「…」，读取失败「!」。悬停有完整说明。
    private func drawStatus(_ status: MeasurementStatus, alignment: NSTextAlignment) {
        let color: NSColor = emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.7) : .tertiaryLabelColor
        if status == .denied, let image = CellStyle.lock {
            let size = image.size
            let x = alignment == .right ? bounds.maxX - 5 - size.width : bounds.minX + 3
            let rect = NSRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            let tinted = NSImage(size: size, flipped: false) { r in
                image.draw(in: r)
                color.set()
                r.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        let glyph: String
        switch status {
        case .pending: glyph = "…"
        case .unavailable: glyph = "!"
        default: glyph = "—"
        }
        let string = NSAttributedString(string: glyph, attributes: [
            .font: CellStyle.metric,
            .foregroundColor: color,
            .paragraphStyle: CellStyle.paragraph(alignment, .byClipping),
        ])
        CellStyle.draw(string, in: bounds.insetBy(dx: 4, dy: 0))
    }

    private func drawText(_ s: String, _ style: ProcTextStyle) {
        guard !s.isEmpty else { return }
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor : (style.secondary ? .secondaryLabelColor : .labelColor)
        let string = NSAttributedString(string: s, attributes: [
            .font: style.monospaced ? CellStyle.textMono : CellStyle.text,
            .foregroundColor: color,
            .paragraphStyle: CellStyle.paragraph(style.alignment, style.middleTruncation ? .byTruncatingMiddle : .byTruncatingTail),
        ])
        CellStyle.draw(string, in: bounds.insetBy(dx: 2, dy: 0))
    }

    private func drawPorts(_ display: PortsDisplay) {
        let secondary: NSColor = emphasized ? .alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
        let primary: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let paragraph = CellStyle.paragraph(.left, .byTruncatingTail)
        let out = NSMutableAttributedString()
        if let ports = display.ports {
            for transport in ListeningPort.Transport.allCases {
                let list = ports.ports(transport)
                guard !list.isEmpty else { continue }
                if out.length > 0 { out.append(NSAttributedString(string: "  ", attributes: [.font: CellStyle.textMono])) }
                out.append(NSAttributedString(string: transport.label + " ", attributes: [.font: CellStyle.portLabel, .foregroundColor: secondary]))
                out.append(NSAttributedString(string: list.map { String($0) }.joined(separator: ", "),
                                              attributes: [.font: CellStyle.textMono, .foregroundColor: primary]))
            }
            if display.missing > 0 && out.length > 0 {
                out.append(NSAttributedString(string: "*", attributes: [.font: CellStyle.textMono, .foregroundColor: secondary]))
            }
        } else {
            drawStatus(display.status, alignment: .left)
            return
        }
        guard out.length > 0 else { return }
        out.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: out.length))
        CellStyle.draw(out, in: bounds.insetBy(dx: 2, dy: 0))
    }

    private func drawTrend(_ values: [UInt8]) {
        guard values.count > 1, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let peak = max(10, Double(values.max() ?? 0))
        let top = min(100, GraphMath.niceCeiling(peak))
        let height: CGFloat = 16
        let rect = CGRect(x: 0, y: (bounds.height - height) / 2 + 2, width: bounds.width, height: height - 4)
        let paths = GraphMath.path(values.map { Double($0) }, in: rect, capacity: ProcessStore.trendCapacity, top: top)
        let color = emphasized ? NSColor.white : NSColor(Theme.cpu)
        ctx.addPath(paths.area.cgPath)
        ctx.setFillColor(color.withAlphaComponent(0.16).cgColor)
        ctx.fillPath()
        ctx.addPath(paths.line.cgPath)
        ctx.setStrokeColor(color.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }
}

/// 「名称」列：缩进、展开箭头、图标、名称和应用组的进程数。
final class NameCellView: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("proc.name")

    private weak var controller: ProcessTableController?
    private let disclosure = NSButton()
    private var name = ""
    private var iconPath: String?
    private var icon: NSImage?
    private var depth = 0
    private var expandable = false
    private var reserveDisclosure = false
    private var expanded = false
    private var context = false
    private var badge: String?

    init(controller: ProcessTableController) {
        self.controller = controller
        super.init(frame: .zero)
        identifier = Self.reuseID
        disclosure.isBordered = false
        disclosure.imagePosition = .imageOnly
        disclosure.setButtonType(.momentaryChange)
        disclosure.target = self
        disclosure.action = #selector(toggle)
        disclosure.refusesFirstResponder = true
        addSubview(disclosure)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            guard backgroundStyle != oldValue else { return }
            disclosure.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
            needsDisplay = true
        }
    }

    func configure(_ row: ProcRow, layout: ProcessLayout) {
        let newBadge: String?
        if case .group(let group) = row.kind {
            let count = group.visibleMembers.count
            newBadge = count > 1 ? String(count) : nil
        } else {
            newBadge = nil
        }
        let changed = name != row.name || iconPath != row.iconPath || depth != row.depth || expandable != (row.childCount > 0)
            || reserveDisclosure != (layout != .flat) || expanded != row.isExpanded || context != row.isContext || badge != newBadge
        guard changed || icon == nil else { return }
        if iconPath != row.iconPath || icon == nil { icon = IconCache.shared.icon(forPath: row.iconPath) }
        name = row.name
        iconPath = row.iconPath
        depth = row.depth
        expandable = row.childCount > 0
        reserveDisclosure = layout != .flat
        expanded = row.isExpanded
        context = row.isContext
        badge = newBadge
        disclosure.isHidden = !expandable
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        disclosure.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        disclosure.setAccessibilityLabel(expanded ? L("收起") : L("展开"))
        setAccessibilityLabel(badge.map { "\(name)，\(L("\($0) 个进程"))" } ?? name)
        needsLayout = true
        needsDisplay = true
    }

    @objc private func toggle() {
        guard let controller, let table = enclosingTableView else { return }
        controller.toggle(row: table.row(for: self))
    }

    private var enclosingTableView: NSTableView? {
        var view = superview
        while let v = view, !(v is NSTableView) { view = v.superview }
        return view as? NSTableView
    }

    private var contentX: CGFloat {
        var x: CGFloat = 2 + CGFloat(depth) * 14
        if expandable || reserveDisclosure { x += 17 }
        return x
    }

    override func layout() {
        super.layout()
        let x: CGFloat = 2 + CGFloat(depth) * 14
        disclosure.frame = NSRect(x: x, y: (bounds.height - 14) / 2, width: 12, height: 14)
    }

    override func draw(_ dirtyRect: NSRect) {
        let emphasized = backgroundStyle == .emphasized
        var x = contentX
        if let icon {
            icon.draw(in: NSRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        x += 21
        var badgeString: NSAttributedString?
        var badgeWidth: CGFloat = 0
        if let badge {
            let s = NSAttributedString(string: badge, attributes: [
                .font: CellStyle.badge,
                .foregroundColor: emphasized ? NSColor.alternateSelectedControlTextColor : NSColor.secondaryLabelColor,
            ])
            badgeString = s
            badgeWidth = ceil(s.size().width) + 10
        }
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor : (context ? .secondaryLabelColor : .labelColor)
        let string = NSAttributedString(string: name, attributes: [
            .font: CellStyle.name, .foregroundColor: color,
            .paragraphStyle: CellStyle.paragraph(.left, .byTruncatingMiddle),
        ])
        let available = max(0, bounds.maxX - x - (badgeString == nil ? 2 : badgeWidth + 8))
        let nameWidth = min(ceil(string.size().width), available)
        CellStyle.draw(string, in: NSRect(x: x, y: 0, width: nameWidth, height: bounds.height))
        if let badgeString {
            let size = badgeString.size()
            let rect = NSRect(x: x + nameWidth + 6, y: (bounds.height - 15) / 2, width: badgeWidth, height: 15)
            (emphasized ? NSColor.white.withAlphaComponent(0.2) : NSColor.labelColor.withAlphaComponent(0.06)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7.5, yRadius: 7.5).fill()
            badgeString.draw(at: NSPoint(x: rect.minX + (rect.width - size.width) / 2, y: rect.midY - size.height / 2))
        }
    }
}

/// 分段标题（「应用 · 2」），横跨整行，滚动时浮在顶端。
final class SectionCellView: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("proc.section")

    var title = "" {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityRoleDescription(L("标题"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let string = NSAttributedString(string: title, attributes: [
            .font: CellStyle.section, .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: CellStyle.paragraph(.left, .byTruncatingTail),
        ])
        CellStyle.draw(string, in: NSRect(x: 10, y: 6, width: bounds.width - 20, height: bounds.height - 6))
    }
}
