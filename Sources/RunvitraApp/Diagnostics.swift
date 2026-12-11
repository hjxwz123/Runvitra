import AppKit
import Foundation
import RunvitraCore
import RunvitraMac
import UniformTypeIdentifiers

/// spindump 与系统诊断（sysdiagnose）：两者都必须以 root 运行。
///
/// 每次由用户主动发起，系统弹出管理员授权对话框；Runvitra 不保存密码，也不安装特权辅助程序。
/// 结果先写到当前用户的临时目录（root 写入后交还给用户），再由 Runvitra 以用户身份移动到
/// 用户在存储面板里选的位置。
@MainActor
final class DiagnosticsController: ObservableObject {
    enum Job: Equatable {
        case spindump(String)
        case sysdiagnose

        var title: String {
            switch self {
            case .spindump(let target): return L("Spindump：\(target)")
            case .sysdiagnose: return L("系统诊断")
            }
        }
    }

    @Published private(set) var job: Job?
    @Published private(set) var startedAt: Date?

    static let spindumpSeconds = 5

    var isBusy: Bool { job != nil }

    // MARK: 带面板的入口

    /// 对选中的进程（nil = 整个系统）运行 spindump，结果保存到用户选择的文件。
    func spindump(target: ProcessRecord?, model: AppModel) {
        guard !isBusy else { return model.show(L("\(job?.title ?? L("诊断"))正在进行，请等它完成。"), isError: true) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.spindumpFileName(target: target)
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.message = target.map { L("对「\($0.name)」（PID \(String($0.pid))）取样 \(Self.spindumpSeconds) 秒。spindump 需要管理员权限，下一步系统会请你输入密码。") }
            ?? L("对所有进程取样 \(Self.spindumpSeconds) 秒。spindump 需要管理员权限，下一步系统会请你输入密码。")
        present(panel, model: model) { [weak self] url in
            self?.runSpindump(target: target, destination: url, model: model) { _ in }
        }
    }

    /// 收集系统诊断，归档保存到用户选择的文件夹。
    func sysdiagnose(model: AppModel) {
        guard !isBusy else { return model.show(L("\(job?.title ?? L("诊断"))正在进行，请等它完成。"), isError: true) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("选取")
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.message = L("选择保存系统诊断归档的文件夹。收集通常需要 2–10 分钟，归档约 100–500 MB，包含系统日志和配置信息，分享前请注意隐私。需要管理员权限。")
        present(panel, model: model) { [weak self] url in
            self?.runSysdiagnose(directory: url, model: model) { _ in }
        }
    }

    private func present(_ panel: NSSavePanel, model: AppModel, then action: @escaping (URL) -> Void) {
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            action(url)
        }
        if let window = model.window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    // MARK: 实际执行（自检直接调用）

    func runSpindump(target: ProcessRecord?, destination: URL, model: AppModel, completion: @escaping (PrivilegedRunner.Outcome) -> Void) {
        if let target {
            // 与结束进程相同：执行前重新核对 PID 与启动时间，PID 已被复用就停止。
            let check = TerminationGuard.check(target: target.identity, name: target.name, current: ProcessSampler.lookupIdentity(pid: target.pid), ownPID: -1)
            guard check == .proceed else {
                model.show(check.message, isError: true)
                return completion(.failed(check.message))
            }
        }
        guard let work = makeWorkDirectory(model: model) else { return completion(.failed(L("无法创建临时目录"))) }
        let temp = work.appendingPathComponent("spindump.txt")
        let command = PrivilegedCommand.spindump(pid: target?.pid, duration: Self.spindumpSeconds, output: temp.path, ownerUID: getuid())
        let label = target.map { L("\($0.name)（PID \(String($0.pid))）") } ?? L("所有进程@@取样对象")
        start(.spindump(label))
        PrivilegedRunner.run(command, prompt: L("Runvitra 需要管理员权限来运行 spindump，对\(label)取样 \(Self.spindumpSeconds) 秒。")) { [weak self] outcome in
            self?.finish(outcome, temp: temp, destination: destination, work: work, model: model, success: L("spindump 报告已保存到 \(destination.path)。"), completion: completion)
        }
    }

    func runSysdiagnose(directory: URL, model: AppModel, completion: @escaping (PrivilegedRunner.Outcome) -> Void) {
        guard let work = makeWorkDirectory(model: model) else { return completion(.failed(L("无法创建临时目录"))) }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd_HH-mm-ss"
        let name = "sysdiagnose_\(formatter.string(from: Date()))"
        let command = PrivilegedCommand.sysdiagnose(directory: work.path, archiveName: name, ownerUID: getuid())
        let temp = URL(fileURLWithPath: command.outputPath)
        let destination = directory.appendingPathComponent(temp.lastPathComponent)
        start(.sysdiagnose)
        model.show(L("正在收集系统诊断，通常需要 2–10 分钟。可以继续使用 Runvitra。"))
        PrivilegedRunner.run(command, prompt: L("Runvitra 需要管理员权限来收集系统诊断（sysdiagnose）。")) { [weak self] outcome in
            self?.finish(outcome, temp: temp, destination: destination, work: work, model: model, success: L("系统诊断已保存到 \(destination.path)。"), completion: completion)
        }
    }

    // MARK: 内部

    private func start(_ job: Job) {
        self.job = job
        startedAt = Date()
    }

    private func makeWorkDirectory(model: AppModel) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Runvitra-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        } catch {
            model.show(L("无法创建临时目录：\(error.localizedDescription)"), isError: true)
            return nil
        }
    }

    private func finish(_ outcome: PrivilegedRunner.Outcome, temp: URL, destination: URL, work: URL, model: AppModel, success: String, completion: (PrivilegedRunner.Outcome) -> Void) {
        job = nil
        startedAt = nil
        defer { try? FileManager.default.removeItem(at: work) }
        switch outcome {
        case .succeeded:
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: temp, to: destination)
                model.show(success)
                if model.snapshot == nil {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
                completion(.succeeded(path: destination.path))
            } catch {
                let message = L("结果已生成，但无法移动到所选位置：\(error.localizedDescription)")
                model.show(message, isError: true)
                completion(.failed(message))
            }
        case .cancelled:
            model.show(L("已取消：没有输入管理员密码。"))
            completion(.cancelled)
        case .failed(let message):
            model.show(L("失败：\(String(message.suffix(300)))"), isError: true)
            completion(.failed(message))
        }
    }

    static func spindumpFileName(target: ProcessRecord?) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        if let target {
            let safe = target.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return "spindump-\(safe)-\(String(target.pid))-\(stamp).txt"
        }
        return "spindump-all-\(stamp).txt"
    }
}
