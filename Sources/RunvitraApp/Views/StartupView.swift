import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac

struct StartupTableRow: Identifiable {
    let item: StartupItem
    var id: String { item.id }
    var name: String { item.name }
    var publisher: String { item.publisher ?? "—" }
    var kind: String { item.kindTitle }
    var status: String { item.status.title }
    var trigger: String { item.trigger }
    var path: String { item.plistPath ?? item.executablePath ?? "" }
}

struct StartupView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var store: StartupStore
    @State private var selection = Set<String>()
    @State private var sortOrder = [KeyPathComparator(\StartupTableRow.name)]

    var body: some View {
        let search = model.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = store.allItems
            .map(StartupTableRow.init)
            .filter { search.isEmpty || $0.name.lowercased().contains(search) || $0.path.lowercased().contains(search) || $0.publisher.lowercased().contains(search) }
            .sorted(using: sortOrder)

        VStack(spacing: 0) {
            CardToolbar {
                if let app = store.thisApp {
                    Toggle(isOn: Binding(
                        get: { app.status == .enabled || app.status == .requiresApproval },
                        set: { store.setThisApp(enabled: $0) }
                    )) {
                        Text(L("登录时启动 Runvitra")).font(.system(size: 12))
                    }
                    .toggleStyle(AccentSwitchStyle(small: true))
                }
                Spacer(minLength: 8)
                if store.isLoading { ProgressView().controlSize(.small) }
                Text(L("\(rows.count) 项")).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                Button(L("读取登录项…")) { store.loadLoginItems() }
                    .buttonStyle(SoftButtonStyle())
                    .help(L("通过「系统事件」只读读取「登录时打开」列表，首次需要自动化授权"))
                Button(L("登录项设置")) { StartupItemsReader.openLoginItemsSettings() }
                    .buttonStyle(SoftButtonStyle())
                    .help(L("系统设置 › 通用 › 登录项与扩展"))
                Button {
                    store.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .help(L("刷新"))
                .accessibilityLabel(L("刷新"))
            }
            if let message = store.message {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }

            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(L("名称"), value: \StartupTableRow.name) { row in
                    HStack(spacing: 6) {
                        FileIcon(path: row.item.appBundlePath ?? row.item.executablePath)
                        Text(row.name).lineLimit(1)
                    }
                }
                .width(min: 160, ideal: 187)
                TableColumn(L("发布者"), value: \StartupTableRow.publisher) { row in
                    Text(row.publisher).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 100, ideal: 136)
                TableColumn(L("类型"), value: \StartupTableRow.kind) { row in
                    Text(row.kind).lineLimit(1)
                }
                .width(min: 120, ideal: 153)
                TableColumn(L("状态"), value: \StartupTableRow.status) { row in
                    Text(row.status).foregroundStyle(row.item.status == .enabled ? Color.primary : Color.secondary)
                }
                .width(min: 60, ideal: 68)
                TableColumn(L("运行时机"), value: \StartupTableRow.trigger) { row in
                    Text(row.trigger).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 119)
                TableColumn(L("路径"), value: \StartupTableRow.path) { row in
                    Text(row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path)
                }
                .width(min: 140, ideal: 255)
            }
            // 首次异步装载完成时以完整数据建立表格，避免空表在 AppKit 布局回调内重载。
            .id(store.hasSnapshot)
            .contextMenu(forSelectionType: String.self) { ids in
                let items = rows.filter { ids.contains($0.id) }.map(\.item)
                Button(L("在访达中显示定义文件")) {
                    NSWorkspace.shared.activateFileViewerSelecting(items.compactMap { $0.plistPath.map(URL.init(fileURLWithPath:)) })
                }
                .disabled(items.allSatisfy { $0.plistPath == nil })
                Button(L("在访达中显示程序")) {
                    NSWorkspace.shared.activateFileViewerSelecting(items.compactMap { item in
                        (item.appBundlePath ?? item.executablePath).map(URL.init(fileURLWithPath:))
                    })
                }
                .disabled(items.allSatisfy { $0.executablePath == nil })
                Divider()
                Button(L("拷贝路径")) {
                    model.copyToPasteboard(items.map { $0.plistPath ?? $0.executablePath ?? "" }.joined(separator: "\n"))
                }
            }

        }
        .onAppear { store.loadIfNeeded() }
    }
}
