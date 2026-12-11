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
                        Text("登录时启动 Runvitra").font(.system(size: 12))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Theme.accent)
                }
                Spacer(minLength: 8)
                if store.isLoading { ProgressView().controlSize(.small) }
                Text("\(rows.count) 项 · 只读").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                Button("读取登录项…") { store.loadLoginItems() }
                    .buttonStyle(SoftButtonStyle())
                    .help("通过「系统事件」只读读取「登录时打开」列表，首次需要自动化授权")
                Button("登录项设置") { StartupItemsReader.openLoginItemsSettings() }
                    .buttonStyle(SoftButtonStyle())
                    .help("系统设置 › 通用 › 登录项与扩展")
                Button {
                    store.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .help("刷新")
                .accessibilityLabel("刷新")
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

        }
        .onAppear { store.loadIfNeeded() }
    }
}
