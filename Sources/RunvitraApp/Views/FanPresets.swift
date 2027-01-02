import SwiftUI
import RunvitraCore

private struct FanModeMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var thermal: ThermalStore
    var compact = false

    private var title: String {
        if thermal.releasing { return L("正在恢复自动…") }
        if thermal.controls.busy || (thermal.curve != nil && !thermal.curveReady) { return L("正在应用…") }
        if let active = thermal.activePreset { return active.name }
        let fans = thermal.snapshot?.fans ?? []
        if fans.isEmpty || fans.contains(where: { $0.mode == .unknown }) { return L("未知") }
        if fans.allSatisfy({ $0.mode == .automatic }) { return L("系统自动") }
        if fans.allSatisfy({ FanCommand.maximum(fan: $0.index).confirmed(by: fans) }) { return L("全速") }
        return L("手动")
    }

    var body: some View {
        Menu {
            Button(L("全部恢复自动")) { thermal.apply(.automatic(fan: nil), model: model) }
            if let fans = thermal.snapshot?.fans, !fans.isEmpty {
                Button(L("全速")) {
                    thermal.apply(.preset(fans.map { $0.rpm(at: 100) }), model: model)
                }
                .disabled(fans.contains { $0.rpm(at: 100) == nil })
                Button(L("均衡曲线")) {
                    thermal.select(FanPreset(name: L("均衡曲线"), settings: fans.map { _ in .curve(.balanced) }), model: model)
                }
                Button(L("强冷曲线")) {
                    thermal.select(FanPreset(name: L("强冷曲线"), settings: fans.map { _ in .curve(.cooling) }), model: model)
                }
            }
            Divider()
            ForEach(thermal.presets) { preset in
                Button {
                    thermal.select(preset, model: model)
                } label: {
                    if thermal.activePreset?.id == preset.id {
                        Label(preset.name, systemImage: "checkmark")
                    } else { Text(preset.name) }
                }
            }
            if compact {
                Divider()
                Button(L("管理风扇预设…")) {
                    model.page = .performance
                    model.performanceDevice = PerfDevice.thermal.id
                    model.showMainWindow()
                }
            }
        } label: {
            Text(title).lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: compact ? 146 : 195)
        .disabled(thermal.installing || thermal.isPreview)
        .accessibilityLabel(L("切换风扇模式"))
        .accessibilityValue(title)
    }
}

struct MenuFanControls: View {
    @ObservedObject var thermal: ThermalStore
    @ObservedObject var feed: RefreshFeed
    var body: some View {
        if let message = thermal.controlError, thermal.snapshot?.hasFans != true {
            Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        if let snapshot = thermal.snapshot, snapshot.hasFans {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "fanblades").foregroundStyle(Theme.fan)
                    FanModeMenu(thermal: thermal, compact: true).controlSize(.small)
                    Spacer()
                    if let t = snapshot.temperature {
                        Text(Format.fixed(t.maximum, 0) + " °C").foregroundStyle(.secondary)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 2) {
                    ForEach(snapshot.fans) { fan in
                        Text(L("\(Int(fan.currentRPM.rounded())) 转/分")).help(fan.name).accessibilityLabel(fan.name)
                            .accessibilityValue(L("\(Int(fan.currentRPM.rounded())) 转每分"))
                    }
                }.lineLimit(1).minimumScaleFactor(0.85)
                if let message = thermal.controlError {
                    Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }.font(.system(size: 12)).monospacedDigit()
        }
    }
}

struct FanPresetBar: View {
    @ObservedObject var thermal: ThermalStore
    let fans: [FanReading]
    @State private var editing: FanPreset?

    var body: some View {
        HStack(spacing: 10) {
            Label(L("风扇模式"), systemImage: "fanblades").font(.headline)
            FanModeMenu(thermal: thermal)
            Spacer(minLength: 4)
            Menu {
                Button(L("新建预设…")) {
                    let settings = fans.map { fan -> FanSetting in
                        guard fan.mode == .manual, let lo = fan.minimumRPM, let hi = fan.maximumRPM, hi > lo,
                              let target = fan.targetRPM else { return .automatic }
                        return .percent(Int(min(100, max(0, (target - lo) * 100 / (hi - lo))).rounded()))
                    }
                    editing = FanPreset(settings: settings)
                }
                if !thermal.presets.isEmpty { Divider() }
                ForEach(thermal.presets) { preset in
                    Button(preset.name) { editing = preset }
                        .disabled(thermal.curve?.id == preset.id)
                }
            } label: {
                Label(L("管理预设"), systemImage: "slider.horizontal.3")
            }.fixedSize().disabled(thermal.isPreview)
        }
        .card(padding: 12)
        .sheet(item: $editing) { preset in
            FanPresetEditor(thermal: thermal, fans: fans, draft: preset)
        }
    }
}

private struct FanPresetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var thermal: ThermalStore
    let fans: [FanReading]
    @State var draft: FanPreset
    private var linked: Bool { draft.linked }
    @State private var confirmDelete = false
    private enum Kind: Hashable { case automatic, fixed, curve }
    private var trimmed: FanPreset {
        var value = draft
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return value
    }
    private var duplicate: Bool {
        thermal.presets.contains { $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(trimmed.name) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("风扇预设")).font(.title2.bold())
            TextField(L("预设名称"), text: $draft.name).textFieldStyle(.roundedBorder)
            if duplicate { Text(L("已有同名预设")).foregroundStyle(.orange) }
            if draft.settings.count > 1 {
                Toggle(L("联动所有风扇，按各自转速范围调节"), isOn: $draft.linked)
                    .onChange(of: linked) { _, on in
                        if on, let first = draft.settings.first { set(first, at: 0) }
                    }
            }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(draft.settings.indices, id: \.self) { index in
                        if !linked || index == 0 { row(index) }
                    }
                }
            }
            if fans.count != draft.settings.count { Text(L("风扇配置与本机不匹配。")).foregroundStyle(.orange) }
            Text(L("保存只更新预设。在风扇模式菜单中选择后才会调速。"))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if let saved = thermal.presets.first(where: { $0.id == draft.id }) {
                    Button(L("删除预设"), role: .destructive) { confirmDelete = true }
                        .confirmationDialog(L("删除这个风扇预设？"), isPresented: $confirmDelete) {
                            Button(L("删除预设"), role: .destructive) { thermal.savePreset(saved, remove: true); dismiss() }
                        }
                }
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存")) { thermal.savePreset(trimmed); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(!trimmed.valid || duplicate || fans.count != draft.settings.count)
            }
        }.padding(22).frame(width: 480, height: draft.usesCurve ? 584 : 420)
    }

    private func set(_ setting: FanSetting, at index: Int) {
        if linked { draft.settings = Array(repeating: setting, count: draft.settings.count) }
        else { draft.settings[index] = setting }
    }

    private func row(_ index: Int) -> some View {
        let setting = draft.settings[index]
        let kind: Kind
        switch setting {
        case .automatic: kind = .automatic
        case .percent: kind = .fixed
        case .curve: kind = .curve
        }
        return VStack(spacing: 12) {
            HStack {
                Text(linked ? L("全部风扇") : L("风扇 \(index + 1)")).font(.headline)
                Spacer()
                Picker("", selection: Binding(get: { kind }, set: { selection in
                    switch selection {
                    case .automatic: set(.automatic, at: index)
                    case .fixed: set(.percent(50), at: index)
                    case .curve: set(.curve(.balanced), at: index)
                    }
                })) {
                    Text(L("自动")).tag(Kind.automatic)
                    Text(L("固定")).tag(Kind.fixed)
                    Text(L("曲线")).tag(Kind.curve)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 215)
            }
            if case .curve(let curve) = setting {
                FanCurveEditor(curve: Binding(get: { curve }, set: { set(.curve($0), at: index) }))
            }
            if case .percent(let percent) = setting {
                HStack {
                    Slider(value: Binding(get: { Double(percent) }, set: { set(.percent(Int($0)), at: index) }), in: 0...100, step: 1)
                    Text("\(percent)%").monospacedDigit().frame(width: 46, alignment: .trailing)
                }
                ForEach(fans.filter { linked || $0.index == index }) { fan in
                    HStack {
                        Text(fan.name)
                        Spacer()
                        if let rpm = fan.rpm(at: Double(percent)) { Text(L("\(rpm) 转/分")).monospacedDigit() }
                        else { Text(L("转速范围不可用")) }
                    }.foregroundStyle(.secondary)
                }
            }
        }.card(padding: 14)
    }
}
