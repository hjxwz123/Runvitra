import AppKit
import SwiftUI
import TaskScopeCore
import TaskScopeMac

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
            HStack(spacing: 10) {
                Button {
                    store.refresh()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                Button {
                    StartupItemsReader.openLoginItemsSettings()
                } label: {
                    Label("打开「登录项与扩展」", systemImage: "gear")
                }
                .help("在系统设置中管理所有登录项和后台项目")
                Button("读取「登录时打开」列表…") {
                    store.loadLoginItems()
                }
                .help("通过「系统事件」读取，只读。首次使用时 macOS 会请求自动化授权。")
                Spacer()
                if let app = store.thisApp {
                    Toggle("登录时启动 TaskScope", isOn: Binding(
                        get: { app.status == .enabled || app.status == .requiresApproval },
                        set: { store.setThisApp(enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                if store.isLoading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if let message = store.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
            Divider()

            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("名称", value: \StartupTableRow.name) { row in
                    HStack(spacing: 6) {
                        FileIcon(path: row.item.appBundlePath ?? row.item.executablePath)
                        Text(row.name).lineLimit(1)
                    }
                }
                .width(min: 160, ideal: 220)
                TableColumn("发布者", value: \StartupTableRow.publisher) { row in
                    Text(row.publisher).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 100, ideal: 160)
                TableColumn("类型", value: \StartupTableRow.kind) { row in
                    Text(row.kind).lineLimit(1)
                }
                .width(min: 120, ideal: 180)
                TableColumn("状态", value: \StartupTableRow.status) { row in
                    Text(row.status).foregroundStyle(row.item.status == .enabled ? Color.primary : Color.secondary)
                }
                .width(min: 60, ideal: 80)
                TableColumn("运行时机", value: \StartupTableRow.trigger) { row in
                    Text(row.trigger).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 140)
                TableColumn("路径", value: \StartupTableRow.path) { row in
                    Text(row.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(row.path)
                }
                .width(min: 140, ideal: 300)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                let items = rows.filter { ids.contains($0.id) }.map(\.item)
                Button("在访达中显示定义文件") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.compactMap { $0.plistPath.map(URL.init(fileURLWithPath:)) })
                }
                .disabled(items.allSatisfy { $0.plistPath == nil })
                Button("在访达中显示程序") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.compactMap { item in
                        (item.appBundlePath ?? item.executablePath).map(URL.init(fileURLWithPath:))
                    })
                }
                .disabled(items.allSatisfy { $0.executablePath == nil })
                Divider()
                Button("拷贝路径") {
                    model.copyToPasteboard(items.map { $0.plistPath ?? $0.executablePath ?? "" }.joined(separator: "\n"))
                }
            }

            FooterBar {
                Text("只读：TaskScope 不修改第三方的启动配置。要启用或停用，请在「系统设置 › 通用 › 登录项与扩展」中操作。")
                Spacer()
                Text("「启动影响」：不支持")
                    .help("macOS 没有与 Windows「启动影响」等价的公开数据。")
            }
        }
        .onAppear { store.loadIfNeeded() }
    }
}
