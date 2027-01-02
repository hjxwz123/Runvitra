import SwiftUI
import RunvitraCore

/// Edits a draft. No sensor reads, timers or hardware writes during a drag.
struct FanCurveEditor: View {
    @Binding var curve: FanCurve
    @State private var selected = 1
    @Namespace private var plot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("最高实时温度 → 转速范围")).font(.callout.weight(.medium))
                Spacer()
                Button(L("均衡")) { curve = .balanced; selected = 1 }
                Button(L("强冷")) { curve = .cooling; selected = 1 }
            }.controlSize(.small)
            GeometryReader { proxy in
                let w = max(1, proxy.size.width - 58), h = max(1, proxy.size.height - 34)
                let x: (Int) -> CGFloat = { 39 + w * CGFloat($0 - 25) / 60 }
                let y: (Int) -> CGFloat = { 10 + h * CGFloat(100 - $0) / 100 }
                let line = Path { path in
                    path.move(to: CGPoint(x: x(25), y: y(curve.points.first?.percent ?? 0)))
                    for p in curve.points { path.addLine(to: CGPoint(x: x(p.degrees), y: y(p.percent))) }
                    path.addLine(to: CGPoint(x: x(85), y: y(100)))
                }
                ZStack(alignment: .topLeading) {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { level in
                        Rectangle().fill(Theme.hairline).frame(width: w, height: 1).position(x: 39 + w / 2, y: y(level))
                        Text("\(level)%").position(x: 16, y: y(level))
                    }
                    ForEach([25, 40, 55, 70, 85], id: \.self) { temp in
                        Text("\(temp)°").position(x: x(temp), y: y(0) + 15)
                    }
                    line.stroke(Theme.fan, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    ForEach(curve.points.indices, id: \.self) { index in
                        let p = curve.points[index]
                        Circle().fill(index == selected ? Theme.fan : Theme.surface)
                            .overlay(Circle().stroke(Theme.fan, lineWidth: 2))
                            .frame(width: 12, height: 12).padding(8).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(plot))
                                .onChanged { event in
                                    selected = index
                                    if abs(event.translation.width) + abs(event.translation.height) < 2 { return }
                                    curve.move(index, degrees: 25 + Int(((event.location.x - 39) * 60 / w).rounded()),
                                               percent: 100 - Int(((event.location.y - 10) * 100 / h).rounded()))
                                })
                            .accessibilityLabel(L("节点 \(index + 1)，\(p.degrees) °C，\(p.percent)%"))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { selected = index }
                            .position(x: x(p.degrees), y: y(p.percent))
                    }
                }.coordinateSpace(name: plot).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }.frame(height: 154)
            if curve.points.indices.contains(selected) {
                let p = curve.points[selected]
                HStack(spacing: 14) {
                    Text(L("节点 \(selected + 1)")).foregroundStyle(.secondary)
                    Stepper("\(p.degrees) °C", value: Binding(get: { p.degrees }, set: {
                        curve.move(selected, degrees: $0, percent: p.percent)
                    }), in: 25...85)
                    Stepper("\(p.percent)%", value: Binding(get: { p.percent }, set: {
                        curve.move(selected, degrees: p.degrees, percent: $0)
                    }), in: 10...100).disabled(selected == curve.points.count - 1)
                }.monospacedDigit()
            }
            Text(L("拖动节点调节，末点固定为全速。需开启免密码调节，温度失效时交还系统。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
