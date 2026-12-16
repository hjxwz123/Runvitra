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

            DetailTable(rows: rows, sortOrder: $sortOrder, selection: $selection, columns: [
                .init(L("名称"), .init(\.name), 160, 187) { .label($0.name, icon: $0.item.appBundlePath ?? $0.item.executablePath) },
                .init(L("发布者"), .init(\.publisher), 100, 136) { .text($0.publisher, secondary: true) },
                .init(L("类型"), .init(\.kind), 120, 153) { .text($0.kind) },
                .init(L("状态"), .init(\.status), 60, 68) { .text($0.status, secondary: $0.item.status != .enabled) },
                .init(L("运行时机"), .init(\.trigger), 90, 119) { .text($0.trigger, secondary: true) },
                .init(L("路径"), .init(\.path), 140, 255) { .text($0.path, secondary: true, path: true) }
            ]) { selected in
                let items = selected.map(\.item)
                let plists = items.compactMap { $0.plistPath.map(URL.init(fileURLWithPath:)) }
                let programs = items.compactMap { ($0.appBundlePath ?? $0.executablePath).map(URL.init(fileURLWithPath:)) }
                return [
                    ActionMenuItem(L("在访达中显示定义文件"), enabled: !plists.isEmpty) {
                        NSWorkspace.shared.activateFileViewerSelecting(plists)
                    },
                    ActionMenuItem(L("在访达中显示程序"), enabled: !programs.isEmpty) {
                        NSWorkspace.shared.activateFileViewerSelecting(programs)
                    },
                    .separator(),
                    ActionMenuItem(L("拷贝路径"), enabled: items.contains { $0.plistPath != nil || $0.executablePath != nil }) {
                        model.copyToPasteboard(items.compactMap { $0.plistPath ?? $0.executablePath }.joined(separator: "\n"))
                    }
                ]
            }
        }
        .onAppear { store.loadIfNeeded() }
    }
}
