import SwiftUI

struct Trace: Identifiable {
    let name: String, color: Color, read: (Frame) -> Double?
    var id: String { name }
    static let cpu = Trace(name: "CPU", color: Ink.aqua, read: { $0.system.cpuPercent })
    static let gpu = Trace(name: "GPU", color: Ink.lilac, read: { $0.hardware.gpuPercent })
    static let cpuPower = Trace(name: "CPU", color: Ink.aqua, read: { $0.hardware.cpuWatts })
    static let gpuPower = Trace(name: "GPU", color: Ink.lilac, read: { $0.hardware.gpuWatts })
    static let anePower = Trace(name: "Neural Engine", color: Ink.amber, read: { $0.hardware.aneWatts })
}

struct RangePicker: View {
    @ObservedObject var monitor: Monitor
    var body: some View {
        HStack(spacing: 2) {
            ForEach([60.0, 300.0, 900.0], id: \.self) { span in
                Button {
                    monitor.span = span
                } label: {
                    Text("\(Int(span / 60))m")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(monitor.span == span ? Ink.text : Ink.muted)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(monitor.span == span ? Color.white.opacity(0.12) : .clear, in: Capsule())
                }.buttonStyle(.plain)
                .accessibilityLabel("Show \(Int(span / 60)) minute history")
                .accessibilityAddTraits(monitor.span == span ? .isSelected : [])
            }
        }.padding(3).background(.black.opacity(0.18), in: Capsule())

    }
}

struct HistoryChart: View {
    let frames: [Frame], span: Double, traces: [Trace], unit: String
    var ceiling: Double? = nil
    var height: CGFloat = 108
    var compact = false
    @State private var hoverRatio: Double?

    private func roundCeiling(_ peak: Double) -> Double {
        guard peak > 0 else { return unit == "W" ? 0.1 : 1 }
        let base = pow(10, floor(log10(peak)))
        for tick in [1.0, 2, 3, 5, 8, 10] where tick * base >= peak { return tick * base }
        return base * 10
    }
    private func label(_ n: Double, limit: Double) -> String {
        if unit == "W" && limit > 0 && limit < 0.1 { return number(n * 1000, limit < 0.005 ? 1 : 0) + "mW" }
        let digits = limit < 0.1 ? 3 : (limit < 1 ? 2 : (limit < 10 ? 1 : 0))
        return number(n, digits) + unit
    }
    var body: some View {
        let end = frames.last?.date.timeIntervalSinceReferenceDate ?? Date.timeIntervalSinceReferenceDate
        let visible = frames.suffix(whileMatches: { $0.date.timeIntervalSinceReferenceDate >= end - span })
        let available = end - (frames.first?.date.timeIntervalSinceReferenceDate ?? end)
        let duration = max(10, min(span, available))
        let start = end - duration
        let maxY = ceiling ?? roundCeiling(visible.reduce(0.0) { peak, frame in
            max(peak, traces.compactMap { $0.read(frame) }.max() ?? 0)
        } * 1.025)
        let selected = hoverRatio.flatMap { x in
            let target = start + duration * x
            let closest = visible.min { abs($0.date.timeIntervalSinceReferenceDate - target) < abs($1.date.timeIntervalSinceReferenceDate - target) }
            return closest.flatMap { abs($0.date.timeIntervalSinceReferenceDate - target) < max(2, $0.interval * 1.5) ? $0 : nil }
        }
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let size = proxy.size
                let trailing: CGFloat = compact ? 0 : 43
                let width = max(1, size.width - trailing - 4)
                let top: CGFloat = 5
                let areaHeight = max(1, size.height - top - 4)
                Canvas { ctx, _ in
                    let ticks = compact ? [0.0, 0.5, 1] : [0.0, 0.25, 0.5, 0.75, 1]
                    for t in ticks {
                        let y = top + (1 - t) * areaHeight
                        var rule = Path()
                        rule.move(to: CGPoint(x: 0, y: y))
                        rule.addLine(to: CGPoint(x: width, y: y))
                        ctx.stroke(rule, with: .color(.white.opacity(0.085)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))
                        if !compact && (t == 0 || t == 0.5 || t == 1) {
                            let text = Text(label(maxY * t, limit: maxY)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Ink.faint)
                            ctx.draw(text, at: CGPoint(x: size.width, y: y), anchor: .trailing)
                        }
                    }
                    for trace in traces.reversed() {
                        var segment = [CGPoint]()
                        func drawSegment() {
                            guard let first = segment.first, let last = segment.last else { return }
                            var path = Path()
                            path.move(to: first)
                            for point in segment.dropFirst() { path.addLine(to: point) }
                            var area = path
                            area.addLine(to: CGPoint(x: last.x, y: areaHeight + top))
                            area.addLine(to: CGPoint(x: first.x, y: areaHeight + top))
                            area.closeSubpath()
                            ctx.fill(area, with: .linearGradient(Gradient(colors: [trace.color.opacity(0.19), trace.color.opacity(0.008)]), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: areaHeight + top)))
                            ctx.stroke(path, with: .color(trace.color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            if segment.count == 1 {
                                ctx.fill(Path(ellipseIn: CGRect(x: last.x-1.5,y:last.y-1.5,width:3,height:3)), with: .color(trace.color))
                            }
                            segment.removeAll(keepingCapacity: true)
                        }
                        var previous: Frame?
                        for frame in visible {
                            if let previous, previous.run != frame.run || frame.date.timeIntervalSince(previous.date) > max(3, 2.5 * frame.interval) { drawSegment() }
                            previous = frame
                            guard let value = trace.read(frame), value.isFinite else { drawSegment(); continue }
                            let x = width * min(1, max(0, (frame.date.timeIntervalSinceReferenceDate - start) / duration))
                            let y = top + areaHeight * (1 - min(1, max(0, value / maxY)))
                            segment.append(CGPoint(x: x, y: y))
                        }
                        let last = segment.last
                        drawSegment()
                        if let last {
                            ctx.fill(Path(ellipseIn: CGRect(x: last.x-2.7,y:last.y-2.7,width:5.4,height:5.4)), with: .color(trace.color))
                        }
                    }
                    if let selected {
                        let x = width * (selected.date.timeIntervalSinceReferenceDate - start) / duration
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: top))
                        line.addLine(to: CGPoint(x: x, y: top+areaHeight))
                        ctx.stroke(line, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hoverRatio = !compact && point.x <= width ? min(1, max(0, point.x / width)) : nil
                    case .ended: hoverRatio = nil
                    }
                }
                if let selected, !compact {
                    HStack(spacing: 8) {
                        ForEach(traces) { trace in
                            Text("\(trace.name) \(trace.read(selected).map { label($0, limit: maxY) } ?? "—")").foregroundStyle(trace.color)
                        }
                    }.font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Ink.base.opacity(0.94), in: RoundedRectangle(cornerRadius: 5)).allowsHitTesting(false)
                    .frame(maxWidth: .infinity, alignment: (hoverRatio ?? 0) > 0.5 ? .leading : .trailing)
                    .padding(.trailing, trailing + 6)
                }
            }.frame(height: height)
            if !compact {
                HStack {
                    Text(duration < 60 ? "−\(Int(duration))s" : "−\(Int(duration / 60))m")
                    Spacer()
                    Text("Latest")
                }.font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(Ink.faint).padding(.trailing, 46)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("History chart")
        .accessibilityValue(traces.map { trace in
            let value = frames.last.flatMap { trace.read($0) }
            return "\(trace.name) \(value.map { label($0, limit: maxY) } ?? "unavailable")"
        }.joined(separator: ", "))
    }
}

private extension Array {
    func suffix(whileMatches predicate: (Element) -> Bool) -> ArraySlice<Element> {
        var first = endIndex
        while first > startIndex && predicate(self[first - 1]) { first -= 1 }
        return self[first...]
    }
}
