import AppKit
import SwiftUI
import RunvitraCore

// 「关于」页：图标、版本、检查更新，以及仓库、问题反馈和许可证三个链接。

struct AboutPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Image(nsImage: settings.appIcon.preview)
                    .resizable()
                    .frame(width: 104, height: 104)
                    .shadow(color: .black.opacity(0.16), radius: 14, y: 7)
                    .accessibilityHidden(true)
                Text("Runvitra")
                    .font(.system(size: 26, weight: .semibold))
                    .padding(.top, 14)
                Text(L("版本 \(UpdateChecker.currentVersion)"))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .help(L("构建 \(UpdateChecker.buildNumber)"))
                    .padding(.top, 3)

                UpdateControls(updates: model.updates)
                    .padding(.top, 18)

                VStack(spacing: 0) {
                    LinkRow(title: L("仓库"), value: RunvitraRepository.name, url: RunvitraRepository.webURL)
                    LinkRow(title: L("问题反馈"), value: nil, url: RunvitraRepository.issuesURL)
                    LinkRow(title: L("许可证"), value: RunvitraRepository.licenseID, url: RunvitraRepository.licenseURL, last: true)
                }
                .cardContainer()
                .frame(width: 340)
                .padding(.top, 28)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
        }
    }
}

/// 检查更新按钮和结果；有新版本时显示下载按钮。
private struct UpdateControls: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    Task { await updates.check() }
                } label: {
                    Text(updates.isChecking ? L("正在检查…") : L("检查更新"))
                }
                .buttonStyle(SoftButtonStyle(prominent: !isAvailable))
                .disabled(updates.isChecking)
                if case .available(let release)? = updates.verdict {
                    Button(updates.isApplying ? L("正在更新…")
                        : L("下载 \(release.version?.description ?? release.tagName)")) {
                        updates.openDownload(release)
                    }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .disabled(updates.isApplying)
                }
            }
            status
        }
    }

    private var isAvailable: Bool {
        if case .available? = updates.verdict { return true }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch updates.verdict {
        case .none, .available?:
            EmptyView()
        case .upToDate?:
            Label(L("已是最新版本"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(Theme.diskRead)
        case .noReleases?:
            Text(L("还没有发布版本"))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case .failed(let message)?:
            Label(L("检查失败：\(message)"), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.orange)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
    }
}

private struct LinkRow: View {
    let title: String
    let value: String?
    let url: URL
    var last = false
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13))
                Spacer(minLength: 12)
                if let value {
                    Text(value).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hovering ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(hovering ? Theme.hover : .clear)
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 14) }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .help(url.absoluteString)
        .accessibilityLabel([title, value].compactMap { $0 }.joined(separator: " "))
    }
}

// MARK: - 许可证文件

/// 随应用附带的 LICENSE.txt（GNU AGPL v3.0 全文）。
enum BundledLicense {
    static var url: URL? { Bundle.main.url(forResource: "LICENSE", withExtension: "txt") }

    static var text: String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
