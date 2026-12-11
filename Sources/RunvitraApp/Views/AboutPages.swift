import AppKit
import SwiftUI
import RunvitraCore

// 「仓库」和「关于」页，以及许可证全文。

// MARK: - 仓库

struct RepositoryPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RepositoryHero()
                HStack(alignment: .top, spacing: 16) {
                    DestinationList()
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 16) {
                        LicenseCard()
                        VersionCard(updates: model.updates)
                    }
                    .frame(width: 300)
                }
            }
            .padding(20)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// 页首横幅：图标、仓库名、简介、标签和两个按钮；右侧是一片「提交热力图」式的装饰格子。
private struct RepositoryHero: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 76, height: 76)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(RunvitraRepository.owner).foregroundStyle(.secondary)
                    Text("/").foregroundStyle(.tertiary)
                    Text(RunvitraRepository.name).fontWeight(.semibold)
                }
                .font(.system(size: 21))
                .accessibilityElement(children: .combine)
                Text(L("进程、性能、风扇与系统信息，一个窗口看全。"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    HeroChip(symbol: "scroll", text: RunvitraRepository.licenseID)
                    HeroChip(symbol: "swift", text: "Swift")
                    HeroChip(symbol: "apple.logo", text: "macOS 14+")
                    HeroChip(symbol: "tag", text: "v\(UpdateChecker.currentVersion)")
                }
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.open(RunvitraRepository.webURL)
                    } label: {
                        Label(L("在 GitHub 上打开"), systemImage: "arrow.up.right")
                    }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    Button {
                        model.copyToPasteboard(RunvitraRepository.webURL.absoluteString)
                        model.show(L("已拷贝仓库链接。"))
                    } label: {
                        Label(L("拷贝链接"), systemImage: "link")
                    }
                    .buttonStyle(SoftButtonStyle())
                }
                .padding(.top, 5)
            }
            .frame(maxWidth: 440, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                LinearGradient(colors: [Theme.accent.opacity(0.10), Theme.accent.opacity(0.0)], startPoint: .topLeading, endPoint: .bottomTrailing)
                ActivityField()
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

private struct HeroChip: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Theme.groupFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

/// 装饰：七行小方格，越靠右越亮，用强调色。只占文字右侧的空白，不与文字重叠。
private struct ActivityField: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 12, gap: CGFloat = 4, rows = 7
            let available = size.width - 600
            guard available > cell * 3 else { return }
            let columns = Int(available / (cell + gap))
            let gridHeight = CGFloat(rows) * (cell + gap) - gap
            let originX = size.width - 24 - CGFloat(columns) * (cell + gap) + gap
            let originY = (size.height - gridHeight) / 2
            let opacities: [Double] = [0.0, 0.22, 0.42, 0.66, 0.92]
            for column in 0..<columns {
                let fade = Double(column + 1) / Double(columns)
                for row in 0..<rows {
                    let rect = CGRect(x: originX + CGFloat(column) * (cell + gap),
                                      y: originY + CGFloat(row) * (cell + gap),
                                      width: cell, height: cell)
                    let path = RoundedRectangle(cornerRadius: 3, style: .continuous).path(in: rect)
                    let level = Self.level(column: column, row: row)
                    if level == 0 {
                        context.fill(path, with: .color(Color.primary.opacity(0.05 + 0.03 * fade)))
                    } else {
                        context.fill(path, with: .color(Theme.accent.opacity(opacities[level] * (0.25 + 0.75 * fade))))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 0…4，确定性：同一位置每次都一样（波形 + 哈希噪声，看起来像一段时间里的活跃度）。
    private static func level(column: Int, row: Int) -> Int {
        var h = UInt64(truncatingIfNeeded: column &* 73_856_093 ^ row &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
        h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
        h ^= h >> 31
        let noise = Double(h % 1000) / 1000
        let wave = 0.5 + 0.32 * sin(Double(column) * 0.55 + Double(row) * 0.35) + 0.18 * sin(Double(column) * 0.17)
        let v = wave * 0.65 + noise * 0.55 - 0.2
        return max(0, min(4, Int(v * 5)))
    }
}

/// 「前往」：仓库里的几个去处，每行带路径。
private struct DestinationList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(L("前往")).padding(.leading, 4)
            VStack(spacing: 0) {
                DestinationRow(symbol: "chevron.left.forwardslash.chevron.right", color: Theme.cpu,
                               title: L("源代码"), detail: L("浏览代码和提交记录"), path: "/", url: RunvitraRepository.webURL)
                DestinationRow(symbol: "shippingbox.fill", color: Theme.accent,
                               title: L("发布版本"), detail: L("下载打包好的 Runvitra.app"), path: "/releases", url: RunvitraRepository.releasesURL)
                DestinationRow(symbol: "exclamationmark.bubble.fill", color: Theme.netSend,
                               title: L("问题反馈"), detail: L("报告问题或提出建议"), path: "/issues", url: RunvitraRepository.issuesURL)
                DestinationRow(symbol: "checkmark.seal.fill", color: Theme.diskRead,
                               title: L("持续集成"), detail: L("每次提交的测试、自检和截图"), path: "/actions", url: RunvitraRepository.actionsURL)
                DestinationRow(symbol: "list.bullet.rectangle.fill", color: Theme.memory,
                               title: L("功能对照"), detail: L("与任务管理器、活动监视器逐项对照"), path: "/docs/feature-parity.md", url: RunvitraRepository.parityURL)
            }
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
    }
}

private struct DestinationRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    let path: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(path)
                    .font(.system(size: 11).monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hovering ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hovering ? Theme.hover : .clear)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .settingsRowSeparator()
        .help(url.absoluteString)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

/// 许可证卡片：名称、一句话说明、阅读全文。
private struct LicenseCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(L("许可证")).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "scroll")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.diskRead)
                        .frame(width: 32, height: 32)
                        .background(Theme.diskRead.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("GNU AGPL v3.0").font(.system(size: 13, weight: .semibold))
                        Text(L("自由软件 · \(RunvitraRepository.licenseID)")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Text(L("可以自由使用、研究、修改和再分发。分发修改后的版本，或让他人通过网络使用它时，须以同一许可证提供完整源代码。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("阅读许可证")) { model.showLicense = true }
                    .buttonStyle(SoftButtonStyle())
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
    }
}

/// 版本卡片：当前版本、检查结果、检查更新 / 下载。
private struct VersionCard: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(L("版本")).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(UpdateChecker.currentVersion)
                        .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    Text(L("构建 \(UpdateChecker.buildNumber)"))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                UpdateStatusLine(updates: updates, compact: true)
                HStack(spacing: 8) {
                    CheckUpdateButton(updates: updates)
                    if case .available(let release)? = updates.verdict {
                        Button(L("下载")) { updates.openDownload(release) }
                            .buttonStyle(SoftButtonStyle())
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
    }
}

// MARK: - 关于

struct AboutPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 112, height: 112)
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                        .accessibilityHidden(true)
                    Text("Runvitra").font(.system(size: 24, weight: .semibold))
                    Text(L("版本 \(UpdateChecker.currentVersion)（\(UpdateChecker.buildNumber)）"))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(L("进程、性能、风扇与系统信息，一个窗口看全。"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        CheckUpdateButton(updates: model.updates)
                        Button(L("GitHub 仓库")) { model.page = .repository }
                            .buttonStyle(SoftButtonStyle())
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 24)

                UpdateStatusLine(updates: model.updates)

                SettingsSection(L("这台 Mac")) {
                    InfoRow(title: "macOS", value: Self.macOSVersion)
                    InfoRow(title: L("处理器"), value: model.performance.cpuInfo.brand)
                    InfoRow(title: L("内存"), value: Format.bytes(ProcessInfo.processInfo.physicalMemory))
                    InfoRow(title: L("架构"), value: Self.architecture)
                }
                .frame(maxWidth: 520)

                SettingsSection("Runvitra") {
                    InfoRow(title: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "—")
                    InfoRow(title: L("数据目录"), value: model.history.fileURL.deletingLastPathComponent().path)
                    InfoRow(title: L("仓库"), value: RunvitraRepository.webURL.absoluteString)
                }
                .frame(maxWidth: 520)

                SettingsSection(L("许可证")) {
                    InfoRow(title: L("许可证"), value: "GNU AGPL v3.0")
                    InfoRow(title: L("版权"), value: RunvitraRepository.copyright)
                    HStack(alignment: .center, spacing: 12) {
                        Text(L("Runvitra 是自由软件，你可以按 GNU AGPL v3.0 的条款再分发和修改它。本程序不提供任何担保。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(L("阅读许可证")) { model.showLicense = true }
                            .buttonStyle(SoftButtonStyle())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .settingsRowSeparator()
                }
                .frame(maxWidth: 520)
                .id("license")

                Text(L("数据只保存在本机，不上传。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
        }
        .onChange(of: model.aboutScrollTarget) { _, target in
            guard let target else { return }
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .bottom) }
        }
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
                text += L("（\(String(cString: buffer))）")
            }
        }
        return text
    }

    private static var architecture: String {
        #if arch(arm64)
        return L("Apple 芯片（arm64）")
        #else
        return ProcessTranslation.isTranslated ? L("Rosetta 转译") : L("Intel（x86_64）")
        #endif
    }
}

private struct CheckUpdateButton: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        Button {
            Task { await updates.check() }
        } label: {
            Text(updates.isChecking ? L("正在检查…") : L("检查更新"))
        }
        .buttonStyle(SoftButtonStyle(prominent: true))
        .disabled(updates.isChecking)
    }
}

/// 检查更新的一行结果（关于页）。
private struct UpdateStatusLine: View {
    @ObservedObject var updates: UpdateChecker
    /// 紧凑：没有检查过时也占一行，「有新版本」不带下载按钮（版本卡片自己放）。
    var compact = false

    var body: some View {
        switch updates.verdict {
        case .none:
            if compact {
                Label(L("还没有检查过更新"), systemImage: "clock")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        case .upToDate(let latest)?:
            Label(L("已是最新版本（GitHub 最新 \(latest)）"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(Theme.diskRead)
        case .noReleases?:
            Label(L("仓库还没有发布版本"), systemImage: "shippingbox")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        case .failed(let message)?:
            Label(L("检查失败：\(message)"), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.orange)
        case .available(let release)?:
            HStack(spacing: 8) {
                Label(L("有新版本 \(release.version?.description ?? release.tagName)"), systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                if !compact {
                    Button(L("下载")) { updates.openDownload(release) }
                        .buttonStyle(SoftButtonStyle(prominent: true))
                }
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

// MARK: - 许可证全文

/// 随应用附带的 LICENSE.txt（GNU AGPL v3.0 全文）。
enum BundledLicense {
    static var url: URL? { Bundle.main.url(forResource: "LICENSE", withExtension: "txt") }

    static var text: String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

struct LicenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let text = BundledLicense.text

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "scroll")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.diskRead)
                    .frame(width: 30, height: 30)
                    .background(Theme.diskRead.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(RunvitraRepository.licenseName).font(.system(size: 13, weight: .semibold))
                    Text(RunvitraRepository.copyright).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ScrollView {
                if let text {
                    Text(verbatim: text)
                        .font(.system(size: 11).monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    Text(L("没有找到随应用附带的许可证文件，可以在 GitHub 上阅读。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(40)
                }
            }
            .background(Theme.canvas)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack {
                Button(L("在 GitHub 上查看")) { NSWorkspace.shared.open(RunvitraRepository.licenseURL) }
                    .buttonStyle(SoftButtonStyle())
                Spacer()
                Button(L("完成")) { dismiss() }
                    .buttonStyle(SoftButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 640, height: 540)
        .background(Theme.surface)
    }
}
