import Foundation
import RunvitraCore

/// 免密码风扇助手（/Library/PrivilegedHelperTools/com.runvitra.fan）的安装状态。
public enum FanHelperInstallation {
    public enum State: Equatable, Sendable {
        /// 没有安装：每次调节都请求管理员密码。
        case notInstalled
        /// 已安装且与随应用打包的版本一致：直接运行，不再询问密码。
        case ready
        /// 已安装，但与当前版本不同（应用更新过）：需要重新授权安装。
        case outdated
        /// 文件存在但属主或权限不对（不是 root 所有的 setuid 文件，或可被他人写入）：不使用。
        case invalid
    }

    public static var installedPath: String { PrivilegedCommand.fanHelperInstallPath }

    public static func state(bundledHelper: String?) -> State {
        var st = stat()
        guard lstat(installedPath, &st) == 0 else { return .notInstalled }
        var dir = stat()
        let parent = (installedPath as NSString).deletingLastPathComponent
        guard lstat(parent, &dir) == 0, dir.st_uid == 0, (dir.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { return .invalid }
        guard (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == 0,
              (st.st_mode & S_ISUID) != 0, (st.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { return .invalid }
        guard let bundledHelper,
              let installed = FileManager.default.contents(atPath: installedPath),
              let bundled = FileManager.default.contents(atPath: bundledHelper) else { return .invalid }
        return installed == bundled ? .ready : .outdated
    }

    /// 直接运行已安装的助手（不经过授权对话框），读取它输出的 JSON 报告。
    public static func run(_ command: FanCommand, language: String) -> (code: Int32, report: FanHelperReport?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: installedPath)
        process.arguments = command.arguments + ["--lang", language]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, nil) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let line = String(decoding: data, as: UTF8.self)
            .split(separator: "\n").last.map(String.init) ?? ""
        return (process.terminationStatus, try? JSONDecoder().decode(FanHelperReport.self, from: Data(line.utf8)))
    }
}
