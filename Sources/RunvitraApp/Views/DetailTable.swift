import AppKit
import SwiftUI
import RunvitraCore

/// 只有当前页持有表格。复用原生单元格，固定行高，避免切页时为每一列创建并测量 SwiftUI 子视图。
struct DetailTable<Row: Identifiable>: NSViewRepresentable {
    struct Column {
        let title: String
        let comparator: KeyPathComparator<Row>
        let minWidth, width, maxWidth: CGFloat
        let numeric: Bool
        let content: (Row) -> Cell

        init(_ title: String, _ comparator: KeyPathComparator<Row>, _ min: CGFloat, _ ideal: CGFloat,
             max: CGFloat = 10_000, numeric: Bool = false, content: @escaping (Row) -> Cell) {
            self.title = title
            self.comparator = comparator
            minWidth = min
            width = ideal
            maxWidth = max
            self.numeric = numeric
            self.content = content
        }
    }

    enum Cell: Equatable {
        case text(String, secondary: Bool = false, path: Bool = false)
        case number(String, secondary: Bool = false, help: String? = nil)
        case metric(MetricDisplay, heat: Bool = false)
        case label(String, icon: String?, badge: String? = nil, help: String? = nil)
        case user(String, fullName: String?)
    }

    let rows: [Row]
    @Binding var sortOrder: [KeyPathComparator<Row>]
    var selection: Binding<Set<Row.ID>>? = nil
    var singleSelection = false
    var rowHeight: CGFloat = 24
    let columns: [Column]
    var menu: (([Row]) -> [NSMenuItem])? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ProcScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        let table = NSTableView()
        table.style = .inset
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = true
        table.usesAutomaticRowHeights = false
        table.rowHeight = rowHeight
        table.rowSizeStyle = .custom
        table.allowsMultipleSelection = !singleSelection
        table.allowsEmptySelection = true
        table.allowsTypeSelect = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for (index, spec) in columns.enumerated() {
            let key = String(index)
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = spec.title
            column.minWidth = spec.minWidth
            column.maxWidth = spec.maxWidth
            column.width = spec.width
            column.headerCell.alignment = spec.numeric ? .right : .left
            column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            table.addTableColumn(column)
        }
        table.sortDescriptors = sortOrder.compactMap { sort in
            var base = sort
            base.order = .forward
            guard let index = columns.firstIndex(where: { $0.comparator == base }) else { return nil }
            return NSSortDescriptor(key: String(index), ascending: sort.order == .forward)
        }
        if menu != nil {
            let contextMenu = NSMenu()
            contextMenu.autoenablesItems = false
            contextMenu.delegate = context.coordinator
            table.menu = contextMenu
        }
        context.coordinator.table = table
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        scroll.onWidthChange = { [weak table, weak scroll] in
            // 滚动区首次拿到实际宽度后才可调整。不要在 tile 的布局回调里重入表格。
            guard let scroll, scroll.contentSize.width > 0 else { return }
            scroll.onWidthChange = nil
            DispatchQueue.main.async { [weak table, weak scroll] in
                guard let table, let scroll, table.frame.width > scroll.contentSize.width + 1 else { return }
                table.sizeToFit()
            }
        }
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        private var source: DetailTable
        weak var table: NSTableView?
        private var applying = false

        init(_ source: DetailTable) { self.source = source }

        func update(_ next: DetailTable) {
            guard let table else { return }
            applying = true
            defer { applying = false }
            source = next
            table.reloadData()
            guard let selection = next.selection else { return }
            let ids = selection.wrappedValue
            let indexes = ids.isEmpty ? IndexSet() : IndexSet(next.rows.indices.filter { ids.contains(next.rows[$0].id) })
            if table.selectedRowIndexes != indexes { table.selectRowIndexes(indexes, byExtendingSelection: false) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { source.rows.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !applying else { return }
            source.sortOrder = tableView.sortDescriptors.compactMap { descriptor in
                guard let key = descriptor.key, let i = Int(key), source.columns.indices.contains(i) else { return nil }
                var comparator = source.columns[i].comparator
                comparator.order = descriptor.ascending ? .forward : .reverse
                return comparator
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { source.selection != nil }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table, let selection = source.selection else { return }
            let ids = Set(table.selectedRowIndexes.filter { source.rows.indices.contains($0) }.map { source.rows[$0].id })
            if ids != selection.wrappedValue { selection.wrappedValue = ids }
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let build = source.menu, source.rows.indices.contains(table.clickedRow) else { return }
            let selected = table.selectedRowIndexes
            let indexes = selected.contains(table.clickedRow) ? selected : IndexSet(integer: table.clickedRow)
            let rows = indexes.filter { source.rows.indices.contains($0) }.map { source.rows[$0] }
            for item in build(rows) { menu.addItem(item) }
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            guard source.rows.indices.contains(row), let first = source.columns.first else { return nil }
            switch first.content(source.rows[row]) {
            case .text(let title, _, _), .user(let title, _), .label(let title, _, _, _): return title
            default: return nil
            }
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let index = Int(column.identifier.rawValue), source.columns.indices.contains(index),
                  source.rows.indices.contains(row) else { return nil }
            let value = source.columns[index].content(source.rows[row])
            switch value {
            case .label(let name, let path, let badge, let help):
                let cell = labelCell(tableView)
                cell.configure(name, icon: IconCache.shared.icon(forPath: path), badge: badge, help: help)
                return cell
            case .user(let name, let fullName):
                let cell = labelCell(tableView)
                cell.configure(name, subtitle: fullName == name ? nil : fullName)
                return cell
            default: break
            }
            let cell = tableView.makeView(withIdentifier: ProcCellView.reuseID, owner: nil) as? ProcCellView ?? ProcCellView()
            switch value {
            case .text(let text, let secondary, let path):
                cell.content = .text(text, ProcTextStyle(secondary: secondary, middleTruncation: path))
            case .number(let text, let secondary, let help):
                cell.content = .text(text, ProcTextStyle(secondary: secondary, monospaced: true, alignment: .right))
                cell.toolTip = help
            case .metric(let metric, let heat):
                cell.content = .metric(metric, bar: heat ? NSColor(Theme.cpu) : nil)
            default: break
            }
            return cell
        }

        private func labelCell(_ table: NSTableView) -> DetailLabelCell {
            table.makeView(withIdentifier: DetailLabelCell.reuseID, owner: nil) as? DetailLabelCell ?? DetailLabelCell()
        }
    }
}

private final class DetailLabelCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("detail.name")
    private var name = ""
    private var detail: String?
    private var icon: NSImage?
    private var badge: String?

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ title: String, icon: NSImage? = nil, subtitle: String? = nil,
                   badge: String? = nil, help: String? = nil) {
        name = title
        self.icon = icon
        self.badge = badge
        detail = subtitle
        toolTip = help
        setAccessibilityLabel([title, subtitle, badge].compactMap { $0 }.joined(separator: " "))
        needsDisplay = true
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if backgroundStyle != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        let primary: NSColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .labelColor
        let secondary: NSColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        icon?.draw(in: NSRect(x: 2, y: bounds.midY - 8, width: 16, height: 16))
        let left: CGFloat = icon == nil ? 2 : 24
        let label = NSAttributedString(string: name, attributes: [.font: CellStyle.name, .foregroundColor: primary,
            .paragraphStyle: CellStyle.paragraph(.left, .byTruncatingTail)])
        var rect = NSRect(x: left, y: 0, width: max(0, bounds.width - left - 2), height: bounds.height)
        if let badge {
            let text = NSAttributedString(string: badge, attributes: [.font: CellStyle.status, .foregroundColor: secondary])
            let width = ceil(text.size().width) + 10
            rect.size.width = max(0, rect.width - width - 5)
            let pill = NSRect(x: left + min(rect.width, ceil(label.size().width)) + 5, y: bounds.midY - 8, width: width, height: 16)
            primary.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()
            CellStyle.draw(text, in: pill.insetBy(dx: 5, dy: 0))
        } else if let detail {
            let sub = NSAttributedString(string: detail, attributes: [.font: CellStyle.status, .foregroundColor: secondary,
                .paragraphStyle: CellStyle.paragraph(.left, .byTruncatingTail)])
            CellStyle.draw(sub, in: rect.offsetBy(dx: 0, dy: -8))
            rect.origin.y += 7
        }
        CellStyle.draw(label, in: rect)
    }
}
