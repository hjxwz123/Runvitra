import AppKit
import Foundation
import SwiftUI
import RunvitraCore
import RunvitraMac

/// 仅用于 CI：`Runvitra --ui-snapshot <目录>`。
///
/// 1. 实际操作各项功能（搜索、排序、筛选、导出、发送信号、调整优先级、正常退出与强制结束、
///    运行任务、启动项 / 服务 / 用户 / 历史记录、菜单栏图标），结果写进 selftest.txt（PASS / FAIL / INFO）；
/// 2. 依次打开每个页面（含活动监视器的每个标签和检查器的每个标签），用浅色和深色外观各截一张
///    窗口图（只截 Runvitra 自己的窗口，不需要屏幕录制权限）；
/// 3. 打开浮动窗口，渲染菜单栏面板、Dock 图标和设置窗口；
/// 然后退出。进程操作只针对自检自己启动的 /bin/sleep。
@MainActor
final class SnapshotDriver {
    let directory: URL
    private var shots: [String] = []
    /// 截图文件名前缀（英文界面的截图放在 en/ 子目录）。
    private var shotPrefix = ""
    private var results: [String] = []
    private var failures = 0
    /// 端口自检启动的 nc 监听进程，截图结束后结束它。
    private var portListener: Process?
    private var portListenerInput: Pipe?
    private var listenerPort: UInt16?
    /// 系统诊断在后台进行，截图结束后检查。
    private var sysdiagnoseStarted: Date?
    private var sysdiagnoseOutcome: PrivilegedRunner.Outcome?

    init(directory: URL) {
        self.directory = directory
    }

    static func fromCommandLine() -> SnapshotDriver? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--ui-snapshot"), index + 1 < args.count else { return nil }
        return SnapshotDriver(directory: URL(fileURLWithPath: args[index + 1], isDirectory: true))
    }

    func start(model: AppModel) {
        RenderCounter.enabled = true
        Task { @MainActor [weak model] in
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let model else { return }
            await self.run(model)
            await self.finishSysdiagnose(model)
            self.writeReports(model)
            self.portListener?.terminate()
            model.willTerminate()
            // 截图模式结束后直接退出（打开过面板时 NSApp.terminate 可能被推迟）。
            exit(0)
        }
    }

    // MARK: 流程

    private func run(_ model: AppModel) async {
        model.window?.setContentSize(NSSize(width: 1180, height: 760))
        model.window?.center()

        // 语言：默认跟随系统（CI 虚拟机的系统语言是英文）。功能检查用简体中文进行，最后再用英文走一遍界面。
        info("语言：默认", "\(model.settings.language.rawValue) → \(model.settings.language.resolved.rawValue)；系统首选 \(AppLanguage.systemLanguages().prefix(3).joined(separator: ", "))")
        check("语言：默认跟随系统", model.settings.language == .system)
        check("语言：启动时菜单使用当前语言", settingsMenuTitle() == L("设置…"), settingsMenuTitle() ?? "没有 ⌘, 菜单项")
        model.settings.language = .zhHans
        await sleep(0.8)
        check("语言：切换后 Runvitra 自己的菜单项随之切换", settingsMenuTitle() == "设置…", settingsMenuTitle() ?? "没有 ⌘, 菜单项")

        await featureTests(model)
        batteryGlyphPreview()
        writeReports(model)

        let passes: [(AppLanguage, NSAppearance.Name)] = [(.zhHans, .aqua), (.zhHans, .darkAqua), (.en, .aqua), (.en, .darkAqua)]
        for (language, appearance) in passes {
            if model.settings.language != language {
                model.settings.language = language
                await sleep(1.0)
            }
            shotPrefix = language == .en ? "en/" : ""
            NSApp.appearance = NSAppearance(named: appearance)
            let suffix = appearance == .aqua ? "light" : "dark"
            model.searchText = ""
            model.showInspector = false
            model.processLens = .overview
            model.processLayout = .grouped
            for page in Page.allCases {
                model.page = page
                await sleep(2.5)
                shot(model.window, "\(page.rawValue)-\(suffix)")
                // 液态玻璃要由窗口服务器合成，cacheDisplay 画不出来：每页再用 screencapture 拍一张真实的。
                await windowServerShot(model.window, "real-\(page.rawValue)-\(suffix)")
            }

            // 设置页的每个分类。
            model.page = .settings
            for category in SettingsCategory.allCases {
                model.settingsCategory = category
                await sleep(1.0)
                shot(model.window, "settings-\(category.rawValue)-\(suffix)")
            }
            model.settingsCategory = .general

            // 进程页：每个透镜、三种排列、最近应用、检查器的每个标签。
            model.page = .processes
            for lens in ProcessLens.allCases where lens != .overview {
                model.processLens = lens
                await sleep(1.6)
                // 能耗分数从连续采样的第二份表格开始有值。
                if lens == .energy {
                    await waitUntil(8) { (model.store.result?.processes ?? []).contains { $0.activity.powerScore.value != nil } }
                    await sleep(0.4)
                }
                shot(model.window, "lens-\(lens.rawValue)-\(suffix)")
            }
            model.processLens = .overview
            if let first = model.store.sections.first(where: { $0.category == .apps })?.items.first(where: { if case .group = $0 { return true } else { return false } }),
               case .group(let g) = first {
                model.expandedGroups = [g.id]
            }
            await sleep(1.4)
            shot(model.window, "layout-grouped-\(suffix)")
            model.expandedGroups = []
            for layout in [ProcessLayout.flat, .tree] {
                model.processLayout = layout
                await sleep(1.6)
                shot(model.window, "layout-\(layout.rawValue)-\(suffix)")
            }
            model.processLayout = .grouped
            model.processFilter = .recentApps
            await sleep(1.6)
            shot(model.window, "filter-recent-apps-\(suffix)")
            model.processFilter = .all
            if let own = ownRecord(model) {
                model.inspect(own.identity)
                for tab in ProcessInspector.Tab.allCases {
                    model.inspectorTab = tab
                    await sleep(1.8)
                    shot(model.window, "inspector-\(tab.rawValue)-\(suffix)")
                    if tab == .files { await windowServerShot(model.window, "real-inspector-\(tab.rawValue)-\(suffix)") }
                }
                model.inspectorTab = .overview
                model.showInspector = false
                model.processSelection = []
            }
            // 按端口搜索，并在检查器里看监听进程。
            if let port = listenerPort {
                model.searchText = ":\(port)"
                model.processLayout = .flat
                if let listener = model.store.result?.processes.first(where: { $0.activity.ports.value?.contains(port: port) == true }) {
                    model.inspect(listener.identity)
                }
                await sleep(1.8)
                shot(model.window, "processes-port-search-\(suffix)")
                await windowServerShot(model.window, "real-processes-port-search-\(suffix)")
                model.showInspector = false
                model.processSelection = []
                model.processLayout = .grouped
                model.searchText = ""
            }

            // 性能页的其他设备：内存、第一块磁盘、第一个网络接口、内容缓存、风扇（虚拟机上用预览数据检查布局）。
            model.page = .performance
            let devices = model.performance.devices
            let extra: [(String, PerfDevice?)] = [
                ("memory", .memory),
                ("disk", devices.first { if case .disk = $0 { return true } else { return false } }),
                ("network", devices.first { if case .network = $0 { return true } else { return false } }),
                ("cache", .cache),
            ]
            for (name, device) in extra {
                guard let device else { continue }
                model.performanceDevice = device.id
                await sleep(1.6)
                shot(model.window, "performance-\(name)-\(suffix)")
            }
            let realThermal = model.thermal.showsTile
            if !realThermal { model.thermal.injectPreview() }
            model.performanceDevice = PerfDevice.thermal.id
            await sleep(1.8)
            shot(model.window, "performance-fans-\(suffix)\(realThermal ? "" : "-preview")")
            if !realThermal { model.thermal.endPreview() }
            model.performanceDevice = PerfDevice.cpu.id

            // 菜单栏（托盘）图标：点按真实的状态栏按钮，截取弹出的概览面板。
            await menuBarPanel(model, suffix: suffix)
        }

        // 英文界面：页面名称已翻译，走完整个界面后没有缺少译文的文字。
        check("语言：英文界面", Page.processes.title == "Processes" && Page.settings.title == "Settings",
              "\(Page.processes.title) / \(Page.settings.title)")
        let missing = Localization.missingTranslations
        check("语言：英文界面没有缺少译文", missing.isEmpty,
              missing.isEmpty ? "" : "\(missing.count) 条：" + missing.prefix(30).joined(separator: " | "))
        shotPrefix = ""
        model.settings.language = .zhHans
        await sleep(1.0)

        await startSysdiagnose(model)

        // 运行新任务面板。
        model.page = .processes
        model.showRunTask = true
        await sleep(1.5)
        shot(model.window?.attachedSheet ?? model.window, "run-task-dark")
        model.showRunTask = false
        await sleep(0.8)

        await layoutSweep(model)
        await floatingWindows(model)
        await menuBarLabels(model)
        await settingsWindow(model)
        await dockTiles(model)
        model.applyAppearance()
        await backgroundModeTest(model)
        model.settings.language = .system
    }

    // MARK: 风扇、页眉点按、后台运行

    private func fanTests(_ model: AppModel) async {
        await waitUntil(6) { model.thermal.snapshot != nil }
        let snap = model.thermal.snapshot
        info("风扇：读取", snap.map { s in
            s.available ? "\(s.fans.count) 个风扇，\(s.temperature?.sensorCount ?? 0) 个温度传感器" : "没有可访问的 SMC"
        } ?? "没有结果")
        guard let helper = ThermalMonitor.helperPath else {
            check("风扇：runvitra-fan 已随应用打包", false)
            return
        }
        check("风扇：runvitra-fan 已随应用打包", true, helper)
        // 读取不需要 root；在没有 SMC 的虚拟机上应返回 69 并写出 JSON 报告。
        let status = runHelper([helper, "status"])
        let report = status.output.data(using: .utf8).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
        let expected: Int32 = (snap?.available ?? false) ? 0 : FanHelperReport.ExitCode.unavailable.rawValue
        check("风扇：status 读取并输出报告", status.code == expected && report != nil, "退出码 \(status.code)，\(report?.message ?? status.output.prefix(120).description)")
        // 调节需要 root：不用 sudo 运行时必须拒绝。
        let denied = runHelper([helper, "auto"])
        check("风扇：没有管理员权限时拒绝调节", denied.code == FanHelperReport.ExitCode.notRoot.rawValue, "退出码 \(denied.code)")
        // 用无密码 sudo 走一遍与授权对话框相同的命令（PrivilegedCommand.fan），检查结果文件交还给当前用户。
        let output = directory.appendingPathComponent("fan-report.json").path
        try? FileManager.default.removeItem(atPath: output)
        let command = PrivilegedCommand.fan(helperPath: helper, command: .automatic(fan: nil), output: output, ownerUID: getuid())
        let outcome = await withCheckedContinuation { (c: CheckedContinuation<PrivilegedRunner.Outcome, Never>) in
            PrivilegedRunner.run(command, prompt: "自检") { c.resume(returning: $0) }
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: output)
        let owner = (attributes?[.ownerAccountID] as? NSNumber)?.uint32Value
        let fileReport = (try? Data(contentsOf: URL(fileURLWithPath: output))).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
        check("风扇：以管理员身份运行助手并取回报告", fileReport != nil && owner == getuid(),
              "\(outcome)；报告：\(fileReport?.message ?? "无")；文件属主 \(owner.map(String.init) ?? "?")")

        // 免密码助手：用无密码 sudo 执行与授权对话框相同的安装命令，之后不用 sudo 直接运行。
        let installed = FanHelperInstallation.installedPath
        let installOutcome = await runPrivileged(.installFanHelper(source: helper))
        model.thermal.refreshHelperState()
        check("免密码助手：安装后可用（root 所有、setuid、与应用内版本一致）", model.thermal.helperState == .ready,
              "\(installOutcome)；状态 \(model.thermal.helperState)")
        if model.thermal.helperState == .ready {
            let direct = runHelper([installed, "status", "--lang", "en"])
            let directReport = direct.output.data(using: .utf8).flatMap { try? JSONDecoder().decode(FanHelperReport.self, from: $0) }
            check("免密码助手：不用 sudo 直接运行并输出报告", direct.code == expected && directReport != nil,
                  "退出码 \(direct.code)，\(directReport?.message ?? direct.output.prefix(120).description)")
            let rootRun = runHelper([installed, "auto"])
            check("免密码助手：以 root 身份执行调节命令（不再被拒绝）", rootRun.code != FanHelperReport.ExitCode.notRoot.rawValue,
                  "退出码 \(rootRun.code)")
            let probe = directory.appendingPathComponent("setuid-probe.json").path
            let rejected = runHelper([installed, "status", "--output", probe])
            check("免密码助手：拒绝 --output（不以 root 写文件）",
                  rejected.code == FanHelperReport.ExitCode.usage.rawValue && !FileManager.default.fileExists(atPath: probe),
                  "退出码 \(rejected.code)")
        }
        let removeOutcome = await runPrivileged(.removeFanHelper())
        model.thermal.refreshHelperState()
        check("免密码助手：移除后恢复每次询问密码", model.thermal.helperState == .notInstalled && !FileManager.default.fileExists(atPath: installed),
              "\(removeOutcome)")
    }

    private func runPrivileged(_ command: PrivilegedCommand) async -> PrivilegedRunner.Outcome {
        await withCheckedContinuation { (c: CheckedContinuation<PrivilegedRunner.Outcome, Never>) in
            PrivilegedRunner.run(command, prompt: "自检") { c.resume(returning: $0) }
        }
    }

    private func runHelper(_ argv: [String]) -> (code: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 工具栏和侧栏：找到按钮在窗口里的位置，合成真实的鼠标点按；再确认红绿灯不压在侧栏内容上。
    private func headerClickTest(_ model: AppModel) async {
        guard let window = model.window else { return }
        model.page = .processes
        model.searchText = ""
        await sleep(1.2)
        let items = window.toolbar?.items ?? []
        info("工具栏", items.map { $0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label }.joined(separator: " | "))

        // 运行新任务
        model.showRunTask = false
        if let item = items.first(where: { $0.label == L("运行新任务") }) {
            var how = "没有视图也没有动作"
            if let view = item.view, view.window === window {
                let r = view.convert(view.bounds, to: nil)
                click(window, at: NSPoint(x: r.midX, y: r.midY))
                how = "点按 x=\(Int(r.midX)) y=\(Int(r.midY))"
            } else if let action = item.action {
                NSApp.sendAction(action, to: item.target, from: item)
                how = "工具栏项的动作"
            }
            await sleep(1.0)
            check("工具栏：「运行新任务」", model.showRunTask, how)
        } else {
            check("工具栏：「运行新任务」", false, "没有找到这个工具栏项")
        }
        model.showRunTask = false
        await sleep(0.6)

        // 搜索框：点按后获得键盘焦点；⌘F 也能聚焦。
        func editing(_ field: NSSearchField) -> Bool { window.firstResponder === field || field.currentEditor() != nil }
        if let field = window.toolbarSearchField, field.window === window {
            let r = field.convert(field.bounds, to: nil)
            click(window, at: NSPoint(x: r.midX, y: r.midY))
            await sleep(0.6)
            check("工具栏：点按搜索框获得焦点", editing(field), "x=\(Int(r.midX)) y=\(Int(r.midY))")
            window.makeFirstResponder(nil)
            await sleep(0.3)
            model.focusSearch()
            await sleep(0.6)
            check("工具栏：⌘F 聚焦搜索框", editing(window.toolbarSearchField ?? field), "")
            window.makeFirstResponder(nil)
        } else {
            check("工具栏：点按搜索框获得焦点", false, "没有找到搜索框")
        }

        // 侧栏：真实点按导航项。
        for page in [Page.performance, .processes] {
            guard let r = ProbeView.locate("sidebar.\(page.rawValue)", in: window) else {
                check("侧栏：点按「\(page.title)」切换页面", false, "没有找到侧栏项")
                continue
            }
            click(window, at: NSPoint(x: r.midX, y: r.midY))
            await sleep(0.8)
            check("侧栏：点按「\(page.title)」切换页面", model.page == page, "y=\(Int(r.midY))，当前 \(model.page.rawValue)")
        }

        // 红绿灯在第一个侧栏项上方，互不遮挡。
        if let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton),
           let first = ProbeView.locate("sidebar.\(Page.allCases[0].rawValue)", in: window) {
            let lights = close.convert(close.bounds, to: nil).union(zoom.convert(zoom.bounds, to: nil))
            check("窗口：红绿灯不压在侧栏内容上", !lights.intersects(first) && lights.minY >= first.maxY,
                  "红绿灯 x=\(Int(lights.minX))…\(Int(lights.maxX)) y=\(Int(lights.minY))…\(Int(lights.maxY))，第一项 y=\(Int(first.minY))…\(Int(first.maxY))")
        }
    }

    /// 进程表：真实点按表头排序、点按选中、方向键展开、右键菜单、透镜换列；刷新时保持滚动位置和选中项。
    private func processTableTests(_ model: AppModel) async {
        guard let window = model.window else { return }
        model.page = .processes
        model.searchText = ""
        model.processFilter = .all
        model.showInspector = false
        model.processLayout = .grouped
        model.processLens = .cpu
        await sleep(0.5)
        model.processLens = .overview
        model.processSelection = []
        model.expandedGroups = []
        await sleep(1.5)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard let table = findView(ProcTableView.self, in: window.contentView), let controller = table.controller,
              let scroll = table.enclosingScrollView else {
            check("进程表：AppKit 表格", false, "没有找到")
            return
        }
        check("进程表：AppKit 表格", table.numberOfRows > 50, "\(table.numberOfRows) 行")

        // 每个透镜显示自己的默认列。
        for lens in [ProcessLens.network, .memory, .overview] {
            model.processLens = lens
            await sleep(0.8)
            let shown = Set(table.tableColumns.filter { !$0.isHidden }.map(\.identifier.rawValue))
            check("进程表：\(lens.title)透镜的列", shown == lens.defaultColumns, shown.sorted().joined(separator: ","))
        }

        // 列宽铺满表格：没有横向溢出，名称列不会吞掉全部宽度。
        func widthCheck(_ label: String) {
            let available = scroll.contentView.bounds.width
            let name = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name"))?.width ?? 0
            check("进程表：列宽适应表格（\(label)）", table.frame.width <= available + 1 && name < available * 0.6,
                  String(format: "表格 %.0f / 可见 %.0f pt，名称列 %.0f pt", table.frame.width, available, name))
        }
        widthCheck("当前窗口")
        if let frame = Optional(window.frame) {
            window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 960, height: frame.height), display: true)
            await sleep(1.0)
            widthCheck("宽 960")
            window.setFrame(frame, display: true)
            await sleep(1.0)
            widthCheck("还原")
        }

        // 点按表头：按名称升序，再点一次降序；排序箭头跟着移动。
        model.processLayout = .flat
        await sleep(1.2)
        func headerClick(_ id: String) async {
            guard let header = table.headerView,
                  let index = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == id }) else { return }
            let rect = header.headerRect(ofColumn: index)
            trackedClick(window, at: header.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
            await sleep(0.8)
        }
        func names(_ count: Int) -> [String] {
            (0..<min(count, table.numberOfRows)).compactMap { controller.row(at: $0)?.name }
        }
        func indicator(_ id: String) -> Bool {
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)).map { table.indicatorImage(in: $0) != nil } ?? false
        }
        check("进程表：默认按 CPU 排序", indicator("cpu") && !indicator("trend"), "")
        // 看表格自己的顺序：进程列表每次采样都会变，和另算的一份排序逐项比较会偶尔对不上。
        func inOrder(_ list: [String], ascending: Bool) -> Bool {
            list.count >= 2 && zip(list, list.dropFirst()).allSatisfy { ProcessSort.compareStrings($0, $1, ascending) != .orderedDescending }
        }
        await headerClick("name")
        check("进程表：点按「名称」表头按名称升序", inOrder(names(15), ascending: true) && indicator("name"), names(5).joined(separator: ", "))
        await headerClick("name")
        check("进程表：再点一次按名称降序", inOrder(names(15), ascending: false) && indicator("name"), names(5).joined(separator: ", "))
        await headerClick("memory")
        let memory = (0..<min(10, table.numberOfRows)).compactMap { controller.row(at: $0)?.primary?.memoryFootprint.value }
        check("进程表：点按「内存」表头从大到小", indicator("memory") && memory == memory.sorted(by: >) && !memory.isEmpty,
              memory.prefix(3).map { Format.bytes($0) }.joined(separator: ", "))

        // 点按一行：选中它，检查器跟着它。
        // 按内存排序时行序会随刷新变化：点按前记下这一行是谁，点按后核对选中的就是它
        //（刷新恰好发生在两者之间时，退而核对表格选中行与模型选中项一致）。
        let target = min(4, table.numberOfRows - 1)
        let rowRect = table.rect(ofRow: target)
        let clickedID = controller.row(at: target)?.id
        trackedClick(window, at: table.convert(NSPoint(x: rowRect.minX + 60, y: rowRect.midY), to: nil))
        await sleep(0.6)
        let selectedRowID = table.selectedRowIndexes.count == 1 ? controller.row(at: table.selectedRow)?.id : nil
        let exact = clickedID != nil && model.processSelection == [clickedID!]
        let consistent = model.processSelection.count == 1 && selectedRowID != nil && model.processSelection == [selectedRowID!]
        check("进程表：点按一行选中它", exact || consistent, "\(model.processSelection.count) 项\(exact ? "" : "（点按后行序已变）")")

        // 刷新几次后，滚动位置和选中项不变（行会按 CPU 重新排序，选中项跟着进程走）。
        model.processLayout = .grouped
        model.processLens = .cpu
        await sleep(1.2)
        table.scrollRowToVisible(min(table.numberOfRows - 1, 300))
        await sleep(0.3)
        let selectedRow = (280..<max(280, table.numberOfRows)).first { index in
            guard let row = controller.row(at: index) else { return false }
            return !row.isSection && row.depth == 0
        }
        if let selectedRow, let id = controller.row(at: selectedRow)?.id {
            model.processSelection = [id]
            await sleep(0.4)
            let origin = scroll.contentView.bounds.origin.y
            let sequence = model.store.result?.sequence
            await waitUntil(12) { (model.store.result?.sequence ?? 0) >= (sequence ?? 0) + 2 }
            await sleep(0.3)
            let moved = abs(scroll.contentView.bounds.origin.y - origin)
            check("进程表：刷新时保持滚动位置", moved < 1, String(format: "刷新 2 次后移动 %.0f pt", moved))
            let still = table.selectedRowIndexes.compactMap { controller.row(at: $0)?.id }
            check("进程表：刷新时保持选中项", still == [id] && model.processSelection == [id], "")
        } else {
            check("进程表：刷新时保持滚动位置", false, "没有找到第 280 行之后的进程")
        }
        table.scrollRowToVisible(0)
        model.processSelection = []

        // 方向键展开 / 收起应用组。
        model.processLens = .overview
        await sleep(1.0)
        let groupIndex = (0..<table.numberOfRows).first { index in
            guard let row = controller.row(at: index), case .group = row.kind else { return false }
            return row.childCount > 0
        }
        if let groupIndex, let group = controller.row(at: groupIndex), case .group(let g) = group.kind {
            model.processSelection = [group.id]
            await sleep(0.4)
            window.makeFirstResponder(table)
            key(window, code: 124, character: NSRightArrowFunctionKey)
            await sleep(0.6)
            let expanded = model.expandedGroups.contains(g.id)
            key(window, code: 123, character: NSLeftArrowFunctionKey)
            await sleep(0.6)
            check("进程表：方向键展开和收起应用组", expanded && !model.expandedGroups.contains(g.id), g.app.name)

            // 右键菜单：针对这一行，包含检查、退出、强制退出、发送信号、拷贝。
            let rect = table.rect(ofRow: groupIndex)
            let point = table.convert(NSPoint(x: rect.minX + 60, y: rect.midY), to: nil)
            if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
               let menu = table.menu(for: event) {
                menu.delegate?.menuNeedsUpdate?(menu)
                let titles = menu.items.map(\.title)
                let expected = [L("检查"), L("退出"), L("强制退出…"), L("发送信号"), L("拷贝 PID")]
                check("进程表：右键菜单", expected.allSatisfy(titles.contains) && menu.items.first?.isEnabled == true,
                      titles.filter { !$0.isEmpty }.joined(separator: "、"))
            } else {
                check("进程表：右键菜单", false, "没有菜单")
            }
        } else {
            check("进程表：方向键展开和收起应用组", false, "没有可展开的应用组")
        }
        model.processSelection = []
        model.processLayout = .grouped
    }

    /// AppKit 的表格和表头在按下鼠标后进入跟踪循环，从事件队列里等松开鼠标：先把松开事件放进队列，再发送按下。
    private func trackedClick(_ window: NSWindow, at point: NSPoint) {
        let time = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: time,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: time + 0.05,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0) else { return }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
    }

    private func key(_ window: NSWindow, code: UInt16, character: Int) {
        let text = String(Character(UnicodeScalar(UInt32(character))!))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                                            isARepeat: false, keyCode: code) {
                window.sendEvent(event)
            }
        }
    }

    private func findView<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let match = findView(type, in: sub) { return match }
        }
        return nil
    }

    /// 合成一次点按。松开事件先放进事件队列：文本框等控件在按下后会自己跑一个跟踪循环，
    /// 从队列里等松开事件；直接 sendEvent 松开会让那个循环永远等下去。
    private func click(_ window: NSWindow, at point: NSPoint) {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
    }

    // MARK: CPU 与能耗

    private struct CPUSnapshot {
        var selfSeconds: Double
        var childSeconds: Double
        var mainThreadSeconds: Double
        var uptime: Double
        var wakeups: UInt64
        var energyNJ: UInt64
    }

    /// 主线程累计 CPU 时间（这个函数在主线程上调用）。
    private func mainThreadSeconds() -> Double {
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }

    private func cpuSnapshot() -> CPUSnapshot {
        func seconds(_ r: rusage) -> Double {
            Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1_000_000
        }
        var me = rusage()
        getrusage(RUSAGE_SELF, &me)
        var children = rusage()
        // RUSAGE_CHILDREN 只包含已经退出并被回收的子进程，不含正在连续采样的 top。
        getrusage(RUSAGE_CHILDREN, &children)
        var info = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        } == 0
        return CPUSnapshot(selfSeconds: seconds(me), childSeconds: seconds(children), mainThreadSeconds: mainThreadSeconds(),
                           uptime: ProcessInfo.processInfo.systemUptime,
                           wakeups: ok ? info.ri_pkg_idle_wkups + info.ri_interrupt_wkups : 0, energyNJ: ok ? info.ri_energy_nj : 0)
    }

    /// 记录一段时间内 Runvitra 自身（以及它运行的 top、nettop 等子进程）的 CPU 占用、唤醒次数和采样耗时。
    @discardableResult
    private func measureCPU(_ model: AppModel, _ label: String, seconds: Double = 20) async -> Double {
        let renders = RenderCounter.counts
        let timed = RenderCounter.seconds
        let processing = model.processingSeconds
        let a = cpuSnapshot()
        var durations: [Double] = []
        var lastSequence = model.store.result?.sequence
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < end {
            await sleep(0.5)
            if let r = model.store.result, r.sequence != lastSequence {
                durations.append(r.duration)
                lastSequence = r.sequence
            }
        }
        let b = cpuSnapshot()
        let wall = max(0.001, b.uptime - a.uptime)
        let selfPercent = (b.selfSeconds - a.selfSeconds) / wall * 100
        let childPercent = (b.childSeconds - a.childSeconds) / wall * 100
        let average = durations.isEmpty ? 0 : durations.reduce(0, +) / Double(durations.count)
        let mainPercent = (b.mainThreadSeconds - a.mainThreadSeconds) / wall * 100
        let processingPercent = (model.processingSeconds - processing) / wall * 100
        let redraws = RenderCounter.counts
            .map { ($0.key, $0.value - (renders[$0.key] ?? 0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: "、")
        let timings = RenderCounter.seconds
            .map { ($0.key, $0.value - (timed[$0.key] ?? 0)) }
            .filter { $0.1 > 0 }
            .map { String(format: "%@ %.1f%%", $0.0, $0.1 / wall * 100) }
            .joined(separator: "、")
        info("CPU 细分（\(label)）", String(format: "主线程 %.1f%%（其中处理采样结果 %.1f%%%@）· 其他线程 %.1f%% · 重绘：%@",
                                         mainPercent, processingPercent, timings.isEmpty ? "" : "，" + timings,
                                         selfPercentOf(a, b, wall) - mainPercent, redraws.isEmpty ? "无" : redraws))
        info("CPU 占用（\(label)）", String(format: "Runvitra %.1f%% · 已回收子进程 %.1f%%（不含运行中的 top）· 唤醒 %.0f 次/秒 · 采样 %d 次、平均 %.0f ms%@",
                                           selfPercent, childPercent, Double(b.wakeups &- a.wakeups) / wall, durations.count, average * 1000,
                                           b.energyNJ > a.energyNJ ? String(format: " · 能耗 %.2f W", Double(b.energyNJ - a.energyNJ) / 1e9 / wall) : ""))
        return selfPercent + childPercent
    }

    private func selfPercentOf(_ a: CPUSnapshot, _ b: CPUSnapshot, _ wall: Double) -> Double {
        (b.selfSeconds - a.selfSeconds) / wall * 100
    }

    /// 各种状态下的 CPU 占用：进程页、性能页、设置页（几乎没有图表）和关闭窗口后。
    private func energyProfile(_ model: AppModel) async {
        model.searchText = ""
        model.showInspector = false
        model.processLens = .overview
        model.processLayout = .grouped
        model.page = .processes
        await sleep(3)
        await measureCPU(model, "进程页")
        // 与优化前的基线（每 1 秒）同条件对比。
        let speed = model.settings.updateSpeed
        model.settings.updateSpeed = .normal
        await sleep(3)
        await measureCPU(model, "进程页 · 每 1 秒")
        model.settings.updateSpeed = speed
        // 同一台机器上对比：不显示表格、平铺排列。
        RenderCounter.hideProcessTable = true
        await sleep(3)
        await measureCPU(model, "进程页 · 不显示表格")
        RenderCounter.hideProcessTable = false
        model.processLayout = .flat
        await sleep(3)
        await measureCPU(model, "进程页 · 平铺")
        model.processLayout = .grouped
        await sleep(3)
        await measureCPU(model, "进程页 · 再测一次")
        model.processLens = .network
        await sleep(3)
        await measureCPU(model, "进程页 · 网络透镜")
        // 仅在能耗透镜上消费相邻两次采样得出的 POWER。
        model.processLens = .energy
        await waitUntil(10) { (model.store.result?.processes ?? []).contains { $0.activity.powerScore.value != nil } }
        let scored = (model.store.result?.processes ?? []).filter { $0.activity.powerScore.value != nil }.count
        check("能耗分数：打开能耗视图后几秒内有实测值", scored > 0, "\(scored) 个进程")
        model.processLens = .memory
        await sleep(3)
        await measureCPU(model, "进程页 · 内存透镜")
        model.processLens = .overview
        model.page = .performance
        await sleep(3)
        await measureCPU(model, "性能页")
        model.page = .settings
        await sleep(3)
        await measureCPU(model, "设置页")
        model.page = .processes
    }

    /// 关闭主窗口：Runvitra 继续运行（只留菜单栏图标），再从菜单栏重新打开。
    private func backgroundModeTest(_ model: AppModel) async {
        await energyProfile(model)
        memory(model, "前台")
        guard let window = model.window else {
            check("后台运行：主窗口存在", false)
            return
        }
        let foreground = model.samplingProfile()
        let sequenceBeforeClose = model.store.result?.sequence ?? 0
        let coverageBeforeClose = model.history.database.coverage.last?.end ?? .distantPast
        let wantsBackground = model.keepsRunningInBackground
        check("后台运行：默认开启", wantsBackground)
        check("后台运行：关闭最后一个窗口时不退出", NSApp.delegate?.applicationShouldTerminateAfterLastWindowClosed?(NSApp) == false)
        window.performClose(nil)
        await sleep(2.5)
        let closed = !(model.window?.isVisible ?? false)
        check("后台运行：点按关闭按钮后窗口关闭、应用仍在运行", closed, "激活策略 \(NSApp.activationPolicy().rawValue)")
        check("后台运行：程序坞图标隐藏（accessory）", NSApp.activationPolicy() == .accessory)
        await sleep(3)
        let closedSequence = model.store.result?.sequence ?? 0
        await sleep(4)
        memory(model, "后台")
        let rendersBeforeClosed = RenderCounter.counts
        await measureCPU(model, "关闭窗口后")
        let closedRedraws = ["ProcessesView", "LensBar", "PulseCard", "PerformanceView"]
            .map { (RenderCounter.counts[$0] ?? 0) - (rendersBeforeClosed[$0] ?? 0) }.reduce(0, +)
        check("关闭窗口后主窗口的视图不再重绘", closedRedraws == 0, "\(closedRedraws) 次")
        if model.settings.historyEnabled && model.settings.historyInBackground && !model.history.pausedByUser {
            check("关窗后保持前台逐进程采样档位", foreground.processes && model.samplingProfile() == foreground)
            check("关窗后继续产生逐进程快照", (model.store.result?.sequence ?? 0) > max(closedSequence, sequenceBeforeClose))
            check("关窗后应用历史覆盖时间继续增加", model.history.state.isRecording &&
                  (model.history.database.coverage.last?.end ?? .distantPast) > coverageBeforeClose)
        } else {
            check("未启用后台记录时不累计资源历史", !model.history.state.isRecording)
        }
        model.showMainWindow()
        await waitUntil(5) { model.window?.isVisible == true }
        check("后台运行：从菜单栏重新打开主窗口", model.window?.isVisible == true && NSApp.activationPolicy() == .regular)
        await sleep(2)
        shot(model.window, "reopened-light")
        memory(model, "重新打开后")

        // 最小化只暂停主窗口绘制，不中断历史。
        if let window = model.window {
            let beforeMiniaturize = model.samplingProfile()
            let lastCoverage = model.history.database.coverage.last?.end ?? .distantPast
            window.miniaturize(nil)
            await waitUntil(6) { !model.mainWindowOnScreen }
            check("最小化后主窗口不可见", !model.uiActive)
            await sleep(2)
            let before = RenderCounter.counts
            await measureCPU(model, "最小化后", seconds: 12)
            if model.settings.historyEnabled && !model.history.pausedByUser {
                check("最小化不中断采样和应用历史", model.samplingProfile() == beforeMiniaturize &&
                      (model.history.database.coverage.last?.end ?? .distantPast) > lastCoverage)
            }
            let tableRedraws = (RenderCounter.counts["ProcessesView"] ?? 0) - (before["ProcessesView"] ?? 0)
            check("最小化后进程表不重绘", tableRedraws == 0, "\(tableRedraws) 次")
            window.deminiaturize(nil)
            await waitUntil(6) { model.mainWindowOnScreen }
            let sequence = model.store.result?.sequence ?? 0
            await waitUntil(6) { (model.store.result?.sequence ?? 0) > sequence && model.samplingProfile().processes }
            check("还原后恢复全速采样", model.uiActive && (model.store.result?.sequence ?? 0) > sequence)
        }
    }

    private func memory(_ model: AppModel, _ label: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        self.info("内存占用（\(label)）", kr == KERN_SUCCESS ? Format.bytes(UInt64(info.phys_footprint)) : "读取失败")
    }

    // MARK: 功能自检

    private func featureTests(_ model: AppModel) async {
        // 1. 采样
        await waitUntil(8) { model.store.processCount > 20 && model.performance.system.cpu.value != nil }
        check("采样：进程数 > 20", model.store.processCount > 20, "\(model.store.processCount) 个进程，\(model.store.deniedCount) 个无权限")
        let own = ownRecord(model)
        check("采样：能找到 Runvitra 自身", own != nil)
        if let own {
            check("采样：自身 CPU 是实测值", own.cpuCorePercent.value != nil, own.cpuCorePercent.status.shortLabel)
            check("采样：自身内存是实测值", own.memoryFootprint.value != nil)
            check("采样：自身线程数", (own.threadCount.value ?? 0) > 1, "\(own.threadCount.value ?? -1)")
            check("活动监视器：自身空闲唤醒有值", own.activity.idleWakeupsRate.value != nil, own.activity.idleWakeupsRate.status.shortLabel)
            check("活动监视器：自身峰值内存有值", own.activity.peakFootprint.value != nil)
            check("活动监视器：自身上下文切换有值", own.activity.contextSwitches.value != nil)
            info("活动监视器：自身 CPU 功耗", Format.measured(own.activity.cpuPowerMilliwatts) { Format.power(milliwatts: $0) } + "（\(own.activity.cpuPowerMilliwatts.status.shortLabel)）")
            info("活动监视器：自身沙盒", Format.measured(own.activity.sandboxed) { $0 ? "是" : "否" })
            info("活动监视器：自身有窗口", Format.measured(own.activity.hasWindows) { $0 ? "是" : "否" })
        }
        // top 补上的数据（被压缩内存、Mach 端口，其他用户进程的 CPU / 内存）
        await topTests(model)

        // 2. 系统指标
        let s = model.performance.system
        check("性能：CPU 利用率", s.cpu.value != nil)
        check("性能：内存统计", s.memory.value != nil, s.memory.value.map { Format.bytes($0.totalBytes) } ?? "")
        check("性能：磁盘设备", !s.disks.isEmpty, "\(s.disks.count) 个")
        check("性能：网络接口", !s.interfaces.isEmpty, "\(s.interfaces.count) 个")
        info("性能：GPU", s.gpus.map { "\($0.name)：\($0.utilization.status.shortLabel)" }.joined(separator: "；"))
        info("能耗：电池", s.battery.value.map { "\(Format.percent($0.chargePercent, digits: 0))，\($0.stateTitle)" } ?? s.battery.status.shortLabel)
        check("活动监视器：线程合计", model.performance.threadTotal.total.value != nil)

        // 3. 逐进程网络与 GPU（等待 nettop 首次结果）
        await waitUntil(10) {
            (model.store.result?.processes ?? []).contains { $0.activity.networkReceivedTotal.value != nil }
        }
        let records = model.store.result?.processes ?? []
        let netCount = records.filter { $0.activity.networkReceivedTotal.value != nil }.count
        let netPending = records.filter { $0.activity.networkReceivedTotal.status == .pending }.count
        check("逐进程网络（nettop）：有实测值", netCount > 0, "\(netCount) 个进程有值，\(netPending) 个等待采样")
        let packetCount = records.filter { $0.activity.networkPacketsInTotal.value != nil && $0.activity.networkPacketsOutTotal.value != nil }.count
        check("逐进程网络（nettop）：收发包数有实测值", packetCount > 0, "\(packetCount) 个进程有包数")
        if let busiest = records.max(by: { ($0.activity.networkPacketsInTotal.value ?? 0) < ($1.activity.networkPacketsInTotal.value ?? 0) }),
           let packets = busiest.activity.networkPacketsInTotal.value, packets > 0 {
            info("逐进程网络：接收包数最多", "\(busiest.name)（\(busiest.userName)）\(packets) 个包")
        }
        let gpuCount = records.filter { $0.activity.gpuTimeTotal.value != nil }.count
        info("逐进程 GPU 时间", gpuCount > 0 ? "\(gpuCount) 个进程有值" : "不支持（本机驱动没有报告逐客户端 GPU 时间）")
        let sleepers = records.filter { $0.activity.preventsSleep.value == true }.map(\.name)
        info("阻止睡眠的进程", sleepers.isEmpty ? "无" : sleepers.prefix(5).joined(separator: "、"))
        // 冷启动的第一份窗口缓存可能早于应用窗口上屏，等下一轮详情采样再断言。
        await waitUntil(10) {
            model.store.result?.processes.contains { $0.activity.hasWindows.value == true } == true
        }
        let windowed = model.store.result?.processes.filter { $0.activity.hasWindows.value == true }.count ?? 0
        check("窗口归属（CGWindowList）", windowed > 0, "\(windowed) 个进程有窗口")

        // 4. 搜索
        let byName = ProcessSearch("Runvitra").filter(model.store.sections).flatMap { $0.items.flatMap(\.records) }
        check("搜索：按名称找到自身", byName.contains { $0.pid == getpid() })
        let byPID = ProcessSearch(String(getpid())).filter(model.store.sections).flatMap { $0.items.flatMap(\.records) }
        check("搜索：按 PID 找到自身", byPID.contains { $0.pid == getpid() })

        // 4b. 端口
        await portTests(model)

        // 5. 排序（每个键升 / 降序，检查结果有序）
        var badKeys: [String] = []
        let sample = Array(records.prefix(160))
        for key in ProcessSortKey.allCases {
            for ascending in [true, false] {
                let sort = ProcessSort(key: key, ascending: ascending)
                let sorted = sample.sorted(by: sort.areInIncreasingOrder)
                let ok = sorted.count == sample.count && zip(sorted, sorted.dropFirst()).allSatisfy { !sort.areInIncreasingOrder($1, $0) }
                if !ok { badKeys.append("\(key.rawValue)\(ascending ? "↑" : "↓")") }
            }
        }
        check("排序：\(ProcessSortKey.allCases.count) 个键双向", badKeys.isEmpty, badKeys.joined(separator: " "))

        // 6. 「显示」筛选与分层
        let uid = getuid()
        var counts: [String] = []
        let appPIDs = Set((model.store.result?.apps ?? []).filter(\.isRegular).map(\.pid))
        for f in ProcessViewFilter.allCases where f != .selected {
            counts.append("\(f.title) \(records.filter { f.includes($0, currentUID: uid, selected: [], appPIDs: appPIDs) }.count)")
        }
        let mine = records.filter { ProcessViewFilter.mine.includes($0, currentUID: uid, selected: []) }.count
        let all = records.filter { ProcessViewFilter.all.includes($0, currentUID: uid, selected: []) }.count
        check("筛选：全部 = 进程总数，我的 ≤ 全部", all == records.count && mine <= all && mine > 0, counts.joined(separator: "，"))
        let tree = ProcessTree.build(records, sort: .default) { _ in true }
        let flat = ProcessTree.flatten(tree)
        check("分层显示：树中进程数 = 进程总数", flat.count == records.count, "根 \(tree.count) 个，共 \(flat.count) 个")
        if let own {
            let selectedOnly = records.filter { ProcessViewFilter.selected.includes($0, currentUID: uid, selected: [own.identity]) }
            check("筛选：所选进程", selectedOnly.count == 1)
        }

        // 7. CSV 导出
        let csv = ProcessCSVExporter.export(sections: model.store.sections, cpuMode: model.settings.cpuMode, logicalCores: model.store.logicalCores)
        let csvURL = directory.appendingPathComponent("snapshot.csv")
        let wrote = (try? csv.write(to: csvURL, atomically: true, encoding: .utf8)) != nil
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        let csvCount = model.store.sections.reduce(0) { $0 + $1.items.reduce(0) { $0 + $1.records.count } }
        check("导出 CSV：行数 = 进程数 + 表头", wrote && lines.count == csvCount + 1, "\(lines.count - 1) 行，\(ProcessCSVExporter.header.count) 列")

        // 8. 进程操作（只对自己启动的 /bin/sleep）
        await processControlTests(model)

        // 9. 运行新任务（结构化参数，不经过 shell）
        let marker = directory.appendingPathComponent("run-task-marker.txt")
        do {
            let pid = try TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/usr/bin/touch"), arguments: [marker.path], workingDirectory: nil)
            await waitUntil(3) { FileManager.default.fileExists(atPath: marker.path) }
            check("运行新任务：运行可执行文件（参数原样传递）", FileManager.default.fileExists(atPath: marker.path), "PID \(pid)")
        } catch {
            check("运行新任务：运行可执行文件", false, error.localizedDescription)
        }
        let semicolon = directory.appendingPathComponent("a;b.txt")
        if (try? TaskLauncher.runExecutable(at: URL(fileURLWithPath: "/usr/bin/touch"), arguments: [semicolon.path], workingDirectory: nil)) != nil {
            await waitUntil(3) { FileManager.default.fileExists(atPath: semicolon.path) }
        }
        check("运行新任务：分号不被 shell 解释", FileManager.default.fileExists(atPath: semicolon.path))
        check("运行新任务：按名称找到应用", TaskLauncher.findApplication(named: "Safari") != nil || TaskLauncher.findApplication(named: "TextEdit") != nil)

        // 10. 启动项、服务、用户
        model.startup.refresh()
        await waitUntil(15) { !model.startup.isLoading && !model.startup.items.isEmpty }
        check("启动应用：读取 launchd 启动项", !model.startup.items.isEmpty, "\(model.startup.items.count) 项")
        model.services.refresh()
        await waitUntil(15) { !model.services.isLoading && !model.services.services.isEmpty }
        let userServices = model.services.services.count
        check("服务：当前用户范围", userServices > 0, "\(userServices) 项，运行中 \(model.services.services.filter { $0.status.pid != nil }.count)")
        model.services.domain = .system
        await sleep(0.5)
        await waitUntil(15) { !model.services.isLoading }
        check("服务：系统范围", !model.services.services.isEmpty, "\(model.services.services.count) 项")
        model.services.domain = .user
        model.refreshSessions()
        await sleep(0.5)
        let summaries = UserAggregator.summarize(
            records: records,
            sessions: model.sessions,
            consoleUID: model.consoleUID,
            uidForName: { UserDirectory.shared.uid(for: $0) },
            fullName: { UserDirectory.shared.fullName(for: $0) }
        )
        check("用户：当前用户有登录会话", !model.sessions.isEmpty, "\(model.sessions.count) 个会话")
        check("用户：区分已登录用户与系统账号", Set(summaries.map(\.kind.label)).count > 1, "\(summaries.count) 个账号")

        // 11. 应用历史记录
        await waitUntil(12) { !model.history.rows(range: .lastHour, appsOnly: false).isEmpty }
        let historyRows = model.history.rows(range: .lastHour, appsOnly: false)
        check("应用历史记录：正在记录", model.history.state.isRecording, model.history.state.title)
        check("应用历史记录：有数据", !historyRows.isEmpty, "\(historyRows.count) 项")
        info("应用历史记录：网络 / 能耗列", "\(historyRows.filter { $0.usage.networkBytes != nil }.count) 项有网络，\(historyRows.filter { $0.usage.energyNanojoules != nil }.count) 项有能耗")

        // 11b. 过去 12 小时内的应用：打开再退出「文本编辑」，它应出现在已退出列表里。
        await recentAppsTests(model)

        // 11c. 登录项（SMAppService.mainApp）
        loginItemTests(model)

        // 11d. 需要管理员权限的诊断（CI 用无密码 sudo 代替授权对话框）
        await diagnosticsTests(model)

        // 11e. 风扇与温度
        await fanTests(model)

        // 11f. 页眉按钮能点（隐藏的标题栏不吞掉点按）
        await headerClickTest(model)

        // 11f2. 进程表（AppKit）的交互
        await processTableTests(model)

        // 11g. 外观与检查更新
        await appearanceAndUpdateTests(model)

        // 12. 菜单栏图标
        let statusWindows = NSApp.windows.filter { String(describing: type(of: $0)).contains("StatusBar") }
        check("菜单栏图标：已显示", !statusWindows.isEmpty, statusWindows.map { String(describing: type(of: $0)) }.joined(separator: ","))

        // 13. 内存细分与打开的文件（检查器，自身进程）
        switch ProcessInspection.memoryBreakdown(pid: getpid()) {
        case .success(let b): check("检查器：内存区域统计", b.residentBytes > 0, "私有 \(Format.bytes(b.privateBytes))，共享 \(Format.bytes(b.sharedBytes))")
        case .failure(let e): check("检查器：内存区域统计", false, e.status.shortLabel)
        }
        switch ProcessInspection.openFiles(pid: getpid()) {
        case .success(let files): check("检查器：打开的文件和端口", !files.isEmpty, "\(files.count) 项")
        case .failure(let e): check("检查器：打开的文件和端口", false, e.status.shortLabel)
        }
        switch ProcessInspection.openFiles(pid: 1) {
        case .failure(let e): check("检查器：其他用户进程显示无权限", e.status == .denied, e.status.shortLabel)
        case .success: check("检查器：其他用户进程显示无权限", false, "意外读到了 launchd 的文件")
        }
    }

    /// top：被压缩内存、Mach 端口数对所有进程可读；其他用户（root）的进程 CPU / 内存由 top 补上，
    /// 其余读不到的项仍是「无权限」而不是 0。
    private func topTests(_ model: AppModel) async {
        // 普通视图用相邻两份 top 表格的 TIME 差值补齐 root 进程的 CPU。
        await waitUntil(20) {
            (model.store.result?.processes ?? []).contains { $0.uid == 0 && $0.topFilledFields.contains(.memory) }
                && (model.store.result?.processes ?? []).contains { $0.uid == 0 && $0.topFilledFields.contains(.cpu) }
        }
        let records = model.store.result?.processes ?? []
        let compressed = records.filter { $0.activity.compressedMemory.value != nil }.count
        check("top：被压缩内存有实测值", compressed > records.count / 2, "\(compressed) / \(records.count) 个进程")
        let own = ownRecord(model)
        check("top：自身 Mach 端口数", (own?.activity.machPorts.value ?? 0) > 0, own.map { Format.measured($0.activity.machPorts) { String($0) } } ?? "")
        let purgeable = records.filter { $0.activity.purgeableMemory.value != nil }.count
        info("top：可清除内存", purgeable > 0 ? "\(purgeable) 个进程有值" : (records.first?.activity.purgeableMemory.status.shortLabel ?? ""))
        info("top：能耗分数", own.map { Format.measured($0.activity.powerScore) { Format.fixed($0, 1) } } ?? "")
        let root = records.first { $0.uid == 0 && $0.topFilledFields.contains(.memory) }
        check("top：root 进程的内存由 top 补上", root != nil, root.map { "\($0.name)：\(Format.measured($0.memoryFootprint) { Format.bytes($0) })" } ?? "没有找到")
        let rootCPU = records.first { $0.uid == 0 && $0.topFilledFields.contains(.cpu) }
        check("top：root 进程的 CPU 由 top 补上", rootCPU != nil, rootCPU.map { "\($0.name)：\(Format.measured($0.cpuCorePercent) { Format.percent($0) })" } ?? "没有找到")
        let launchd = records.first { $0.pid == 1 }
        check("「无权限」与 0 区分：launchd 的磁盘读取仍显示无权限",
              launchd?.diskReadTotal.status == .denied,
              launchd.map { $0.diskReadTotal.status.shortLabel } ?? "没有 launchd")
        check("「无权限」与 0 区分：launchd 的实际内存（top 不提供）仍显示无权限",
              launchd?.residentMemory.status == .denied,
              launchd.map { $0.residentMemory.status.shortLabel } ?? "")
        let csv = ProcessCSVExporter.export(sections: model.store.sections, cpuMode: model.settings.cpuMode, logicalCores: model.store.logicalCores)
        check("top：CSV 标明数据来源", csv.contains(",libproc+top"), "")
    }

    private func recentAppsTests(_ model: AppModel) async {
        let own = Bundle.main.bundleIdentifier.map { "app:" + $0 }
        check("过去 12 小时内的应用：记录了 Runvitra 自身",
              model.history.database.recentApps(now: Date()).contains { $0.key == own },
              "\(model.history.database.recentApps(now: Date()).count) 个应用")
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        guard FileManager.default.fileExists(atPath: textEdit.path) else {
            info("过去 12 小时内的应用：已退出", "没有「文本编辑」，跳过")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        let app = try? await NSWorkspace.shared.openApplication(at: textEdit, configuration: configuration)
        await waitUntil(10) {
            model.history.database.recentApps(now: Date()).contains { $0.key == "app:com.apple.TextEdit" }
        }
        check("过去 12 小时内的应用：记录到新打开的应用", model.history.database.recentApps(now: Date()).contains { $0.key == "app:com.apple.TextEdit" })
        app?.terminate()
        await waitUntil(8) { app?.isTerminated ?? true }
        if !(app?.isTerminated ?? true) { app?.forceTerminate() }
        await sleep(2.5)
        let quit = model.history.recentQuitApps(running: model.store.result?.apps ?? [])
        check("过去 12 小时内的应用：退出后出现在已退出列表", quit.apps.contains { $0.key == "app:com.apple.TextEdit" },
              quit.apps.map(\.name).joined(separator: "、"))
        let running = model.store.result?.apps.filter(\.isRegular).map(\.pid) ?? []
        let visible = (model.store.result?.processes ?? []).filter {
            ProcessViewFilter.recentApps.includes($0, currentUID: getuid(), selected: [], appPIDs: Set(running))
        }
        check("过去 12 小时内的应用：表格列出正在运行的应用", visible.contains { $0.pid == getpid() }, "\(visible.count) 个")
    }

    private func loginItemTests(_ model: AppModel) {
        guard StartupItemsReader.canManageThisApp else {
            info("登录项", "不是以 .app 运行，跳过")
            return
        }
        let before = StartupItemsReader.thisAppItem()?.status
        do {
            try StartupItemsReader.setThisAppEnabled(true)
            let on = StartupItemsReader.thisAppItem()?.status
            check("登录时打开：注册后状态为已开启或等待批准", on == .enabled || on == .requiresApproval, on.map { "\($0)" } ?? "nil")
            try StartupItemsReader.setThisAppEnabled(false)
            let off = StartupItemsReader.thisAppItem()?.status
            check("登录时打开：取消注册后恢复", off != .enabled, off.map { "\($0)" } ?? "nil")
        } catch {
            // CI 虚拟机里的 ad-hoc 签名应用可能不能注册登录项；记录原因，需要在真机上验证。
            info("登录时打开（SMAppService）", "注册失败：\(error.localizedDescription)（之前状态：\(before.map { "\($0)" } ?? "nil")）")
        }
        model.startup.refreshThisApp()
    }

    private func diagnosticsTests(_ model: AppModel) async {
        guard let own = ownRecord(model) else { return }
        let destination = directory.appendingPathComponent("spindump-runvitra.txt")
        let outcome: PrivilegedRunner.Outcome = await withCheckedContinuation { continuation in
            model.diagnostics.runSpindump(target: own, destination: destination, model: model) { continuation.resume(returning: $0) }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        check("Spindump（管理员）：对自身取样并保存报告", outcome == .succeeded(path: destination.path) && size > 1000, "\(outcome)，\(Format.bytes(UInt64(size)))")
        if let text = try? String(contentsOf: destination, encoding: .utf8) {
            let command = text.split(separator: "\n").first { $0.hasPrefix("Command:") }.map(String.init) ?? ""
            check("Spindump：报告属于 Runvitra", command.contains("Runvitra"), command.replacingOccurrences(of: "  ", with: " "))
        }
        model.toast = nil

        // 已退出的 PID：不执行（与结束进程相同的身份核对）。
        var gone = own
        gone.identity = ProcessIdentity(pid: own.pid, startMicroseconds: own.identity.startMicroseconds &+ 1)
        let refused: PrivilegedRunner.Outcome = await withCheckedContinuation { continuation in
            model.diagnostics.runSpindump(target: gone, destination: directory.appendingPathComponent("spindump-refused.txt"), model: model) { continuation.resume(returning: $0) }
        }
        check("Spindump：启动时间不符时拒绝执行", refused != .succeeded(path: directory.appendingPathComponent("spindump-refused.txt").path), "\(refused)")
        model.toast = nil

    }

    /// 系统诊断要几分钟：页面截图之后在后台开始（避免进度条出现在每张截图里），全部截图结束后再检查结果。
    private func startSysdiagnose(_ model: AppModel) async {
        sysdiagnoseStarted = Date()
        model.diagnostics.runSysdiagnose(directory: directory, model: model) { [weak self] outcome in
            self?.sysdiagnoseOutcome = outcome
        }
        await sleep(1.5)
        check("系统诊断：开始后侧栏显示进度", model.diagnostics.job == .sysdiagnose)
        model.page = .processes
        await sleep(1)
        shot(model.window, "diagnostics-progress-dark")
        model.toast = nil
    }

    /// 截图结束后等待系统诊断完成。
    private func finishSysdiagnose(_ model: AppModel) async {
        guard let started = sysdiagnoseStarted else { return }
        await waitUntil(600) { self.sysdiagnoseOutcome != nil }
        let elapsed = Format.duration(Date().timeIntervalSince(started))
        guard let outcome = sysdiagnoseOutcome else {
            check("系统诊断（管理员）：10 分钟内完成", false, "已等待 \(elapsed)")
            return
        }
        if case .succeeded(let path) = outcome {
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
            check("系统诊断（管理员）：生成归档并移到所选文件夹", size > 1_000_000 && path.hasPrefix(directory.path), "\(URL(fileURLWithPath: path).lastPathComponent)，\(Format.bytes(UInt64(size)))，用时 \(elapsed)")
            // 归档很大，不作为 CI 构件上传。
            try? FileManager.default.removeItem(atPath: path)
        } else {
            check("系统诊断（管理员）：生成归档", false, "\(outcome)，用时 \(elapsed)")
        }
    }

    /// 监听端口：自身打开的 TCP / UDP 套接字能读到；nc 子进程的端口经过采样进入进程表，
    /// 可以按端口搜索、排序和导出；其他用户的进程显示「无权限」而不是「没有端口」。
    private func portTests(_ model: AppModel) async {
        let tcp = Self.openSocket(type: SOCK_STREAM)
        let udp = Self.openSocket(type: SOCK_DGRAM)
        switch PortScanner.scan(pid: getpid()) {
        case .value(let p):
            check("端口：读到自身监听的 TCP 端口", tcp.map { t in p.listening.contains { $0.transport == .tcp && $0.port == t.port } } ?? false, p.summary)
            check("端口：读到自身绑定的 UDP 端口", udp.map { u in p.listening.contains { $0.transport == .udp && $0.port == u.port } } ?? false, p.summary)
        case let other:
            check("端口：读到自身监听的端口", false, other.status.shortLabel)
        }
        if let tcp { close(tcp.fd) }
        if let udp { close(udp.fd) }
        let launchd = PortScanner.scan(pid: 1)
        check("端口：其他用户的进程显示无权限，不显示为没有端口", launchd.status == .denied, launchd.status.shortLabel)

        // nc 监听 127.0.0.1 上的端口；端口被占用时 nc 立即退出，换下一个。
        var listener: Process?
        var port: UInt16 = 0
        for candidate in UInt16(3000)...UInt16(3009) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
            p.arguments = ["-l", "127.0.0.1", String(candidate)]
            let input = Pipe()
            p.standardInput = input
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { break }
            await sleep(0.6)
            if p.isRunning {
                listener = p
                port = candidate
                portListenerInput = input
                break
            }
        }
        guard let listener else {
            check("端口：启动 nc 监听进程", false, "nc 无法监听 3000–3009")
            return
        }
        portListener = listener
        listenerPort = port
        let pid = listener.processIdentifier
        func record() -> ProcessRecord? { model.store.result?.processes.first { $0.pid == pid } }
        model.refreshNow()
        await waitUntil(10) { record()?.activity.ports.value?.contains(port: port) == true }
        check("端口：进程表显示 nc 监听的端口", record()?.activity.ports.value?.contains(port: port) == true,
              record().map { "\($0.name) (\($0.pid))：\(Format.measured($0.activity.ports) { $0.summary })" } ?? "没有找到 nc")
        let found = ProcessSearch(":\(port)").filter(model.store.sections).flatMap { $0.items.flatMap(\.records) }
        check("端口：搜索「:\(port)」只找到监听该端口的进程", found.contains { $0.pid == pid } && found.allSatisfy { $0.activity.ports.value?.contains(port: port) == true }, "\(found.count) 个结果")
        let records = model.store.result?.processes ?? []
        let sorted = records.sorted(by: ProcessSort(key: .ports, ascending: true).areInIncreasingOrder)
        let listeners = records.filter { $0.activity.ports.value.map { !$0.isEmpty } ?? false }
        check("端口：按端口排序时监听端口的进程排在最前", !listeners.isEmpty && sorted.prefix(listeners.count).allSatisfy { $0.activity.ports.value.map { !$0.isEmpty } ?? false },
              listeners.prefix(6).map { "\($0.name) \($0.activity.ports.value?.summary ?? "")" }.joined(separator: "，"))
        let readable = records.filter { $0.activity.ports.isMeasured }.count
        let denied = records.filter { $0.activity.ports.status == .denied }.count
        info("端口：可读取的进程", "\(readable) 个可读，\(denied) 个无权限，\(listeners.count) 个在监听")
        let csv = ProcessCSVExporter.export(sections: model.store.sections, cpuMode: model.settings.cpuMode, logicalCores: model.store.logicalCores)
        check("端口：CSV 写出监听地址", csv.contains("tcp/127.0.0.1:\(port)"))
    }

    /// 在 127.0.0.1 上打开一个由系统分配端口的套接字（TCP 会开始监听）。
    private static func openSocket(type: Int32) -> (fd: Int32, port: UInt16)? {
        let fd = socket(AF_INET, type, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
        }
        guard bound == 0, type != SOCK_STREAM || listen(fd, 4) == 0 else { close(fd); return nil }
        var out = sockaddr_in()
        var outLength = length
        let named = withUnsafeMutablePointer(to: &out) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &outLength) }
        }
        guard named == 0 else { close(fd); return nil }
        return (fd, UInt16(bigEndian: out.sin_port))
    }

    private func processControlTests(_ model: AppModel) async {
        func spawnSleep() -> Process? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["300"]
            return (try? p.run()) != nil ? p : nil
        }
        func record(_ pid: Int32) -> ProcessRecord? { model.store.result?.processes.first { $0.pid == pid } }
        func waitForRecord(_ pid: Int32) async -> ProcessRecord? {
            model.refreshNow()
            await waitUntil(5) { record(pid) != nil }
            return record(pid)
        }

        if let p = spawnSleep(), let r = await waitForRecord(p.processIdentifier) {
            // 暂停 / 继续（SIGSTOP 需确认，SIGCONT 不需要）
            model.requestSignal(.stop, identities: [r.identity])
            check("发送信号：SIGSTOP 先弹出确认", model.signalRequest != nil)
            if let request = model.signalRequest { model.perform(request) }
            model.refreshNow()
            await waitUntil(4) { record(p.processIdentifier)?.runState == .stopped }
            check("发送信号：SIGSTOP 暂停进程", record(p.processIdentifier)?.runState == .stopped, record(p.processIdentifier)?.runState.label ?? "—")
            model.requestSignal(.resume, identities: [r.identity])
            check("发送信号：SIGCONT 不需要确认", model.signalRequest == nil)
            model.refreshNow()
            await waitUntil(4) { record(p.processIdentifier).map { $0.runState != .stopped } ?? false }
            check("发送信号：SIGCONT 继续运行", record(p.processIdentifier).map { $0.runState != .stopped } ?? false, record(p.processIdentifier)?.runState.label ?? "—")

            // 降低优先级
            let outcome = ProcessControl.setPriority(r.identity, name: r.name, currentNice: ProcessControl.currentNice(pid: r.pid), processUID: r.uid, level: .low)
            check("设置优先级：降低为「低」", outcome.isSuccess && ProcessControl.currentNice(pid: r.pid) == 20, outcome.message)

            // 结束前核对启动时间：PID 相同但启动时间不同必须被拒绝
            let stale = ProcessIdentity(pid: r.pid, startMicroseconds: r.identity.startMicroseconds &+ 1_000_000)
            let refused = ProcessControl.terminate(stale, name: r.name, kind: .forceKill)
            check("结束进程：PID 相同但启动时间不同 → 拒绝", !refused.isSuccess && p.isRunning, refused.message)

            // 正常退出（已在对话框中确认）
            model.requestTermination(kind: .quit, rowIDs: [AppModel.rowID(for: r.identity)], confirmed: true)
            await waitUntil(4) { !p.isRunning }
            check("结束进程：正常退出（SIGTERM）", !p.isRunning)
        } else {
            check("进程操作：启动测试进程", false)
        }

        // 强制结束：未确认时必须先弹确认框
        if let p = spawnSleep(), let r = await waitForRecord(p.processIdentifier) {
            model.page = .performance
            model.requestTermination(kind: .forceKill, rowIDs: [AppModel.rowID(for: r.identity)])
            check("强制结束：未确认时先弹出确认框", model.terminationRequest != nil && p.isRunning)
            await sleep(1.2)
            shot(model.window?.attachedSheet ?? model.window, "confirm-force-kill-light")
            if let request = model.terminationRequest { model.perform(request) }
            await waitUntil(4) { !p.isRunning }
            check("强制结束：确认后进程结束（SIGKILL）", !p.isRunning)
        }

        // 受保护的进程
        if let launchd = model.store.result?.processes.first(where: { $0.pid == 1 }) {
            model.requestTermination(kind: .forceKill, rowIDs: [AppModel.rowID(for: launchd.identity)])
            check("保护：拒绝结束 launchd", model.terminationRequest == nil)
            info("保护：提示文字", model.toast?.text ?? "无")
            model.toast = nil
        }
        model.page = .processes
    }

    // MARK: 浮动窗口、菜单栏、设置、Dock

    private func floatingWindows(_ model: AppModel) async {
        guard let open = model.openWindowHandler else {
            check("浮动窗口：openWindow 可用", false)
            return
        }
        for id in [FloatingWindowID.cpuUsage, FloatingWindowID.cpuHistory, FloatingWindowID.gpuHistory] {
            let before = Set(NSApp.windows.map(ObjectIdentifier.init))
            open(id)
            await sleep(2.5)
            let window = NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0.isVisible && $0 !== model.window }
            check("浮动窗口：\(id)", window != nil, window.map { "「\($0.title)」\($0.level == .floating ? "，置顶" : "")" } ?? "没有打开")
            if let window {
                shot(window, "window-\(id)")
                window.close()
            }
        }
    }

    private var statusBarWindow: NSWindow? {
        NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") }
    }

    private func findButton(in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton { return button }
        for sub in view.subviews {
            if let found = findButton(in: sub) { return found }
        }
        return nil
    }

    private var menuBarChecked = false

    private func menuBarPanel(_ model: AppModel, suffix: String) async {
        guard let statusWindow = statusBarWindow, let button = findButton(in: statusWindow.contentView) else {
            if !menuBarChecked { check("菜单栏图标：找到状态栏按钮", false) }
            menuBarChecked = true
            return
        }
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        button.performClick(nil)
        await sleep(1.5)
        let panel = NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0.isVisible }
            ?? NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("MenuBarExtra") }
        if !menuBarChecked {
            check("菜单栏图标：点按后弹出概览面板", panel != nil, panel.map { String(describing: type(of: $0)) } ?? "没有弹出")
            menuBarChecked = true
        }
        if let panel {
            shot(panel, "menubar-panel-\(suffix)")
            await windowServerShot(panel, "real-menubar-panel-\(suffix)")
            // 再点一次按钮关闭面板，让 MenuBarExtra 的开合状态保持一致（只 orderOut 的话，
            // 下一次点按会被当成「关闭」）。
            button.performClick(nil)
            await sleep(0.6)
            if panel.isVisible { panel.orderOut(nil) }
        }
        await sleep(0.5)
    }

    private func menuBarLabels(_ model: AppModel) async {
        let original = model.settings.menuBarLabel
        var ok = 0
        for style in MenuBarLabelStyle.allCases {
            model.settings.menuBarLabel = style
            await sleep(1.2)
            if let window = statusBarWindow {
                shot(window, "menubar-item-\(style.rawValue)")
                ok += 1
            }
        }
        check("菜单栏图标：\(MenuBarLabelStyle.allCases.count) 种显示样式", ok == MenuBarLabelStyle.allCases.count)
        model.settings.menuBarLabel = original
    }

    /// 窗口缩到最小和中等大小，每个页面截图，检查组件不溢出窗口。
    private func layoutSweep(_ model: AppModel) async {
        if let frame = NSScreen.main?.visibleFrame {
            info("屏幕可用区域", "\(Int(frame.width))×\(Int(frame.height))")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        for size in [NSSize(width: 960, height: 600), NSSize(width: 1000, height: 650)] {
            model.window?.setContentSize(size)
            await sleep(1.0)
            // 窗口整体大小（最小尺寸约束的是工具栏以下的区域，最多相差一个工具栏高度）。
            let actual = model.window?.frame.size ?? .zero
            // 标题栏高度随系统变化（macOS 15 为 28，macOS 26 为 32）。
            let titlebar = model.window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 28
            check("窗口：可以缩到 \(Int(size.width))×\(Int(size.height))",
                  abs(actual.width - size.width) < 2 && actual.height >= size.height - 2 && actual.height <= size.height + max(30, titlebar + 2),
                  "窗口 \(Int(actual.width))×\(Int(actual.height))，标题栏 \(Int(titlebar))")
            let tag = "\(Int(size.width))x\(Int(size.height))"
            // 最小尺寸下用窗口服务器截图（cacheDisplay 画不出液态玻璃，侧栏会是空白）。
            let smallest = size.width < 980
            for page in Page.allCases {
                model.page = page
                await sleep(1.2)
                if smallest && ([.processes, .performance, .settings, .about] as [Page]).contains(page) {
                    await windowServerShot(model.window, "real-layout-\(tag)-\(page.rawValue)")
                } else {
                    shot(model.window, "layout-\(tag)-\(page.rawValue)")
                }
            }
            if let window = model.window, let content = window.contentView {
                let bounds = content.convert(content.bounds, to: nil)
                let first = ProbeView.locate("sidebar.\(Page.processes.rawValue)", in: window)
                let last = ProbeView.locate("sidebar.\(Page.about.rawValue)", in: window)
                check("窗口 \(tag)：侧栏完整显示",
                      first.map { bounds.contains($0) } == true && last.map { bounds.contains($0) } == true,
                      "第一项 \(first.map { "y=\(Int($0.minY))…\(Int($0.maxY))" } ?? "不可见")，最后一项 \(last.map { "y=\(Int($0.minY))…\(Int($0.maxY))" } ?? "不可见")")
            }
            // 进程页：内存透镜 + 检查器（最挤的组合）。
            model.page = .processes
            model.processLens = .memory
            model.showSummary = true
            if let own = ownRecord(model) { model.inspect(own.identity) }
            model.showInspector = true
            await sleep(1.6)
            if smallest {
                await windowServerShot(model.window, "real-layout-\(tag)-processes-inspector")
            } else {
                shot(model.window, "layout-\(tag)-processes-inspector")
            }
            model.processLens = .disk
            await sleep(1.2)
            shot(model.window, "layout-\(tag)-processes-disk")
            model.showInspector = false
            model.processLens = .overview
            // 设置页最宽的分类、风扇页。
            model.page = .settings
            model.settingsCategory = .alerts
            await sleep(1.0)
            shot(model.window, "layout-\(tag)-settings-alerts")
            model.settingsCategory = .general
            let realThermal = model.thermal.snapshot?.available == true
            if !realThermal { model.thermal.injectPreview() }
            model.page = .performance
            model.performanceDevice = PerfDevice.thermal.id
            await sleep(1.2)
            shot(model.window, "layout-\(tag)-performance-thermal")
            model.performanceDevice = PerfDevice.cpu.id
            if !realThermal { model.thermal.endPreview() }
        }
        model.window?.setContentSize(NSSize(width: 1180, height: 760))
        model.page = .processes
        await sleep(0.8)
    }

    private func settingsMenuTitle() -> String? {
        NSApp.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == "," }?.title
    }

    /// 设置页：⌘, 菜单项打开主窗口里的设置页。
    private func settingsWindow(_ model: AppModel) async {
        model.page = .processes
        await sleep(0.5)
        if let appMenu = NSApp.mainMenu?.items.first?.submenu,
           let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
            check("设置：「设置…」菜单项（⌘,）", appMenu.items[index].title == L("设置…"),
                  "「\(appMenu.items[index].title)」；应用菜单：" + appMenu.items.map(\.title).filter { !$0.isEmpty }.joined(separator: " | "))
            appMenu.performActionForItem(at: index)
            await sleep(1.0)
            check("设置：菜单项打开主窗口里的设置页", model.page == .settings)
        } else {
            check("设置：「设置…」菜单项（⌘,）", false,
                  "没有找到 ⌘, 菜单项；应用菜单：" + (NSApp.mainMenu?.items.first?.submenu?.items.map(\.title).joined(separator: " | ") ?? "无"))
        }
        model.page = .processes
    }

    /// 外观跟随系统 / 浅色 / 深色，强调色可选；检查更新能完成。
    private func appearanceAndUpdateTests(_ model: AppModel) async {
        check("外观：默认跟随系统", model.settings.appearance == .system && NSApp.appearance == nil)
        model.settings.appearance = .dark
        await sleep(0.6)
        check("外观：选择深色", NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        model.settings.appearance = .light
        await sleep(0.6)
        check("外观：选择浅色", NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua)
        model.settings.appearance = .system
        await sleep(0.6)
        check("外观：恢复跟随系统", NSApp.appearance == nil)
        let license = BundledLicense.text ?? ""
        check("许可证：随应用附带 AGPL-3.0 全文", license.contains("GNU AFFERO GENERAL PUBLIC LICENSE") && license.contains("Version 3, 19 November 2007"),
              "\(license.split(separator: "\n", omittingEmptySubsequences: false).count) 行")
        check("许可证：Info.plist 版权声明", (Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String)?.contains("AGPL") == true)
        let original = model.settings.accent
        model.settings.accent = .green
        await sleep(0.4)
        check("外观：强调色", AccentChoice.current == .green)
        model.settings.accent = original

        let started = Date()
        await model.updates.check()
        let detail: String
        switch model.updates.verdict {
        case .upToDate(let latest)?: detail = "已是最新（GitHub 最新 \(latest)）"
        case .available(let r)?: detail = "有新版本 \(r.tagName)"
        case .noReleases?: detail = "仓库还没有发布版本"
        case .failed(let m)?: detail = "失败：\(m)"
        case nil: detail = "没有结果"
        }
        check("检查更新：请求完成", model.updates.verdict != nil, "\(detail)，用时 \(Format.fixed(Date().timeIntervalSince(started), 1)) 秒")
        model.updates.reset()
    }

    private func dockTiles(_ model: AppModel) async {
        let original = model.settings.dockIconMode
        var produced: [String] = []
        for mode in DockIconMode.allCases where mode != .appIcon {
            model.settings.dockIconMode = mode
            model.dockTile.update(model: model)
            await sleep(0.3)
            if let view = NSApp.dockTile.contentView {
                view.frame = NSRect(x: 0, y: 0, width: 128, height: 128)
                if save(view: view, name: "dock-\(mode.rawValue)") { produced.append(mode.rawValue) }
            }
        }
        check("Dock 图标：\(DockIconMode.allCases.count - 1) 种实时图标", produced.count == DockIconMode.allCases.count - 1, produced.joined(separator: ","))
        model.settings.dockIconMode = original
        model.dockTile.update(model: model)
    }

    // MARK: 工具

    private func ownRecord(_ model: AppModel) -> ProcessRecord? {
        model.store.result?.processes.first { $0.pid == getpid() }
    }

    private func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        results.append("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
    }

    private func info(_ name: String, _ detail: String) {
        results.append("INFO  \(name)  — \(detail)")
    }

    private func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// 电池图标的各种状态。CI 虚拟机没有电池，用模拟数据渲染一张对照图，检查电量填充、颜色和充电标记。
    private func batteryGlyphPreview() {
        func status(_ percent: Double, _ state: BatteryStatus.ChargeState, lowPower: Bool = false) -> BatteryStatus {
            BatteryStatus(name: "preview", chargePercent: percent, powerSource: state == .discharging ? .battery : .ac,
                          chargeState: state, timeRemaining: .pending, health: nil, lowPowerMode: lowPower)
        }
        let samples = [status(5, .discharging), status(15, .discharging), status(35, .discharging), status(80, .discharging),
                       status(60, .discharging, lowPower: true), status(45, .charging), status(80, .notCharging), status(100, .charged)]
        for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            let content = VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, b in
                    HStack(spacing: 10) {
                        BatteryGlyph(battery: b, height: 10)
                        BatteryGlyph(battery: b, height: 12)
                        BatteryGlyph(battery: b, height: 16)
                        Text(verbatim: "\(Format.percent(b.chargePercent, digits: 0)) · \(b.stateTitle)").font(.system(size: 12))
                    }
                }
            }
            .padding(16)
            .background(scheme == .dark ? Color(white: 0.13) : Color.white)
            .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let name = "battery-glyphs-\(suffix)"
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                  (try? data.write(to: directory.appendingPathComponent(name + ".png"))) != nil else {
                shots.append("\(name).png: failed")
                continue
            }
            shots.append("\(name).png: ok")
        }
    }

    private func waitUntil(_ seconds: Double, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            await sleep(0.25)
        }
    }

    private func shot(_ window: NSWindow?, _ shortName: String) {
        let name = shotPrefix + shortName
        if !shotPrefix.isEmpty {
            try? FileManager.default.createDirectory(at: directory.appendingPathComponent(shotPrefix), withIntermediateDirectories: true)
        }
        // 写一行日志，便于把系统日志里的 SwiftUI 警告对应到具体页面。
        FileHandle.standardError.write(Data("[snapshot] \(Date()) \(name)\n".utf8))
        guard let window, let view = window.contentView?.superview ?? window.contentView else {
            shots.append("\(name).png: failed (no window)")
            return
        }
        shots.append("\(name).png: \(save(view: view, name: name) ? "ok" : "failed")")
    }

    /// 请 CI 脚本用 screencapture 拍这个窗口（窗口服务器合成的画面，含真实的玻璃效果）。
    /// 应用写请求文件，脚本拍完写完成文件；本地运行没有脚本时等 4 秒后跳过。
    private func windowServerShot(_ window: NSWindow?, _ shortName: String) async {
        guard let window else { return }
        let name = shotPrefix + shortName
        let request = directory.appendingPathComponent(".capture-request")
        let done = directory.appendingPathComponent(".capture-done")
        try? FileManager.default.removeItem(at: done)
        guard (try? "\(window.windowNumber) \(name)\n".write(to: request, atomically: true, encoding: .utf8)) != nil else { return }
        await waitUntil(4) { FileManager.default.fileExists(atPath: done.path) }
        let ok = FileManager.default.fileExists(atPath: directory.appendingPathComponent(name + ".png").path)
        shots.append("\(name).png: \(ok ? "ok (screencapture)" : "skipped (no capture helper)")")
        try? FileManager.default.removeItem(at: request)
        try? FileManager.default.removeItem(at: done)
    }

    @discardableResult
    private func save(view: NSView, name: String) -> Bool {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rect = view.bounds
        guard rect.width > 0, rect.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return false }
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: directory.appendingPathComponent(name + ".png"))) != nil
    }

    private func writeReports(_ model: AppModel) {
        let summary = shots.joined(separator: "\n") + "\nprocesses=\(model.store.processCount) denied=\(model.store.deniedCount)\n"
        try? summary.write(to: directory.appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)
        let passed = results.filter { $0.hasPrefix("PASS") }.count
        let report = results.joined(separator: "\n") + "\n\n\(passed) 项通过，\(failures) 项失败\n"
        try? report.write(to: directory.appendingPathComponent("selftest.txt"), atomically: true, encoding: .utf8)
    }
}
