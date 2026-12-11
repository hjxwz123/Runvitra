import AppKit
import SwiftUI
import RunvitraCore
import RunvitraMac
import UniformTypeIdentifiers

/// 「运行新任务」。参数逐项填写，以数组传给系统，不经过 shell；不以管理员身份运行。
struct RunTaskSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case application, executable
        var id: String { rawValue }
        var title: String { self == .application ? L("打开应用") : L("运行可执行文件") }
    }

    struct Argument: Identifiable, Equatable {
        let id = UUID()
        var value: String
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .application
    @State private var appQuery = ""
    @State private var appURL: URL?
    @State private var executableURL: URL?
    @State private var workingDirectory: URL?
    @State private var arguments: [Argument] = []
    @State private var pasteLine = ""
    @State private var error: String?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("运行新任务")).font(.title3.weight(.semibold))
            Picker(L("类型"), selection: $mode) {
                ForEach(Mode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mode == .application {
                HStack {
                    TextField(L("应用名称或 Bundle ID，例如 Safari 或 com.apple.Safari"), text: $appQuery)
                        .textFieldStyle(.roundedBorder)
                    Button(L("选择应用…"), action: chooseApplication)
                }
                if let appURL = chosenAppURL {
                    Label(appURL.path, systemImage: "app").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Text(executableURL?.path ?? L("尚未选择可执行文件"))
                        .font(.callout.monospaced())
                        .foregroundStyle(executableURL == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(L("选择文件…"), action: chooseExecutable)
                }
                HStack {
                    Text(L("工作目录：") + (workingDirectory?.path ?? L("默认")))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(L("选择…"), action: chooseDirectory).controlSize(.small)
                    if workingDirectory != nil {
                        Button(L("清除")) { workingDirectory = nil }.controlSize(.small)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("参数（每行一个，按原样传递）")).font(.callout)
                    Spacer()
                    Button {
                        arguments.append(Argument(value: ""))
                    } label: {
                        Label(L("添加参数"), systemImage: "plus")
                    }
                    .controlSize(.small)
                }
                ForEach($arguments) { $arg in
                    HStack {
                        TextField(L("参数"), text: $arg.value)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                        Button {
                            arguments.removeAll { $0.id == arg.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("删除参数"))
                    }
                }
                HStack {
                    TextField(L("或粘贴一行参数，按引号拆分（不展开变量、通配符）"), text: $pasteLine)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                    Button(L("拆分并添加")) { splitPasteLine() }
                        .controlSize(.small)
                        .disabled(pasteLine.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Text(L("参数以数组形式直接交给程序，不经过 shell：不会执行管道、重定向、变量替换或通配符。Runvitra 不以管理员身份运行任务。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("运行")) { run() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(running || !canRun)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var canRun: Bool {
        switch mode {
        case .application: return chosenAppURL != nil || !appQuery.trimmingCharacters(in: .whitespaces).isEmpty
        case .executable: return executableURL != nil
        }
    }

    private var argumentValues: [String] { arguments.map(\.value) }

    /// 通过「选择应用…」选中的应用；用户随后改了名称时不再使用。
    private var chosenAppURL: URL? {
        guard let appURL, appURL.deletingPathExtension().lastPathComponent == appQuery else { return nil }
        return appURL
    }

    private func splitPasteLine() {
        do {
            let parts = try ArgumentTokenizer.tokenize(pasteLine)
            arguments.append(contentsOf: parts.map { Argument(value: $0) })
            pasteLine = ""
            error = nil
        } catch ArgumentTokenizer.TokenizeError.unterminatedQuote(let q) {
            error = L("引号 \(q) 没有闭合。")
        } catch {
            self.error = L("行尾的反斜杠后面缺少字符。")
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            appURL = url
            appQuery = url.deletingPathExtension().lastPathComponent
        }
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = L("选择要运行的可执行文件")
        if panel.runModal() == .OK, let url = panel.url {
            executableURL = url
            error = nil
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { workingDirectory = panel.url }
    }

    private func run() {
        error = nil
        switch mode {
        case .application:
            guard let url = chosenAppURL ?? TaskLauncher.findApplication(named: appQuery) else {
                error = L("找不到名为「\(appQuery)」的应用。可以点「选择应用…」手动选择。")
                return
            }
            running = true
            TaskLauncher.openApplication(at: url, arguments: argumentValues) { result in
                running = false
                switch result {
                case .success(let pid):
                    model.show(L("已打开「\(url.deletingPathExtension().lastPathComponent)」\(pid > 0 ? L("（PID \(pid)）") : "")。"))
                    model.refreshNow()
                    dismiss()
                case .failure(let e):
                    error = L("无法打开：\(e.localizedDescription)")
                }
            }
        case .executable:
            guard let url = executableURL else { return }
            do {
                let pid = try TaskLauncher.runExecutable(at: url, arguments: argumentValues, workingDirectory: workingDirectory)
                model.show(L("已运行「\(url.lastPathComponent)」（PID \(pid)）。输出已丢弃。"))
                model.refreshNow()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
