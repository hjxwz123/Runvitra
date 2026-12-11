import AppKit
import SwiftUI
import RunvitraCore

// 「仓库」和「关于」页。

struct RepositoryPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 仓库卡片
                HStack(spacing: 14) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(
                            LinearGradient(colors: [Theme.diskRead, Theme.netReceive], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(RunvitraRepository.owner) / \(RunvitraRepository.name)")
                            .font(.system(size: 16, weight: .semibold))
                        Text(RunvitraRepository.webURL.absoluteString)
                            .font(.system(size: 12).monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("拷贝链接") { model.copyToPasteboard(RunvitraRepository.webURL.absoluteString); model.show("已拷贝仓库链接。") }
                        .buttonStyle(SoftButtonStyle())
                    Button("在浏览器中打开") { NSWorkspace.shared.open(RunvitraRepository.webURL) }
                        .buttonStyle(SoftButtonStyle(prominent: true))
                }
                .card(padding: 16)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    LinkTile(title: "问题反馈", detail: "报告问题或提出建议", symbol: "exclamationmark.bubble", color: Theme.netSend, url: RunvitraRepository.issuesURL)
                    LinkTile(title: "发布版本", detail: "下载打包好的 Runvitra.app", symbol: "arrow.down.app", color: Theme.accent, url: RunvitraRepository.releasesURL)
                    LinkTile(title: "持续集成", detail: "每次提交的测试、自检和截图", symbol: "checkmark.seal", color: Theme.diskRead, url: RunvitraRepository.actionsURL)
                    LinkTile(title: "功能对照", detail: "任务管理器与活动监视器逐项对照", symbol: "list.bullet.rectangle", color: Theme.memory, url: RunvitraRepository.parityURL)
                }

                SettingsSection("从源码编译") {
                    CommandRow(command: RunvitraRepository.cloneCommand)
                    CommandRow(command: "cd Runvitra && ./scripts/build-app.sh")
                    CommandRow(command: "open build/Runvitra.app")
                }

                UpdateCard(updates: model.updates)
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LinkTile: View {
    let title: String
    let detail: String
    let symbol: String
    let color: Color
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(hovering ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .help(url.absoluteString)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

private struct CommandRow: View {
    @EnvironmentObject private var model: AppModel
    let command: String

    var body: some View {
        HStack(spacing: 10) {
            Text("$").font(.system(size: 12, weight: .semibold).monospaced()).foregroundStyle(.tertiary)
            Text(command).font(.system(size: 12).monospaced()).textSelection(.enabled)
            Spacer()
            Button {
                model.copyToPasteboard(command)
                model.show("已拷贝。")
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(IconButtonStyle())
            .help("拷贝")
            .accessibilityLabel("拷贝命令")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .settingsRowSeparator()
    }
}

struct AboutPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 112, height: 112)
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                        .accessibilityHidden(true)
                    Text("Runvitra").font(.system(size: 24, weight: .semibold))
                    Text("版本 \(UpdateChecker.currentVersion)（\(UpdateChecker.buildNumber)）")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("进程、性能、风扇与系统信息，一个窗口看全。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        CheckUpdateButton(updates: model.updates)
                        Button("GitHub 仓库") { model.page = .repository }
                            .buttonStyle(SoftButtonStyle())
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 24)

                UpdateStatusLine(updates: model.updates)

                SettingsSection("这台 Mac") {
                    InfoRow(title: "macOS", value: Self.macOSVersion)
                    InfoRow(title: "处理器", value: model.performance.cpuInfo.brand)
                    InfoRow(title: "内存", value: Format.bytes(ProcessInfo.processInfo.physicalMemory))
                    InfoRow(title: "架构", value: Self.architecture)
                }
                .frame(maxWidth: 520)

                SettingsSection("Runvitra") {
                    InfoRow(title: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "—")
                    InfoRow(title: "数据目录", value: model.history.fileURL.deletingLastPathComponent().path)
                    InfoRow(title: "仓库", value: RunvitraRepository.webURL.absoluteString)
                }
                .frame(maxWidth: 520)

                Text("数据只保存在本机，不上传。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
        }
    }

    /// 「15.8.2（24H232）」。
    private static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var text = "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        var size = 0
        if sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 {
                text += "（\(String(cString: buffer))）"
            }
        }
        return text
    }

    private static var architecture: String {
        #if arch(arm64)
        return "Apple 芯片（arm64）"
        #else
        return ProcessTranslation.isTranslated ? "Rosetta 转译" : "Intel（x86_64）"
        #endif
    }
}

private struct CheckUpdateButton: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        Button {
            Task { await updates.check() }
        } label: {
            Text(updates.isChecking ? "正在检查…" : "检查更新")
        }
        .buttonStyle(SoftButtonStyle(prominent: true))
        .disabled(updates.isChecking)
    }
}

/// 检查更新的一行结果（关于页）。
private struct UpdateStatusLine: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        switch updates.verdict {
        case .none:
            EmptyView()
        case .upToDate(let latest)?:
            Label("已是最新版本（GitHub 最新 \(latest)）", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(Theme.diskRead)
        case .noReleases?:
            Label("仓库还没有发布版本", systemImage: "shippingbox")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case .failed(let message)?:
            Label("检查失败：\(message)", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.orange)
        case .available(let release)?:
            HStack(spacing: 8) {
                Label("有新版本 \(release.version?.description ?? release.tagName)", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                Button("下载") { updates.openDownload(release) }
                    .buttonStyle(SoftButtonStyle(prominent: true))
            }
        }
    }
}

private struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(value).font(.system(size: 12)).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .settingsRowSeparator()
        .accessibilityElement(children: .combine)
    }
}

/// 是否在 Rosetta 下运行（sysctl.proc_translated）。
enum ProcessTranslation {
    static var isTranslated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }
}
