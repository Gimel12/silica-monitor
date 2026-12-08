import SwiftUI

struct OverviewPage: View {
    @ObservedObject var monitor: Monitor

    private var frame: Frame? { monitor.latest }
    private var startupDisk: VolumeReading? { frame?.system.volumes.first { $0.path == "/" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GeometryReader { geometry in
                HStack(spacing: 14) {
                    activity.frame(width: max(0, geometry.size.width - 14) * 0.62)
                    power
                }
            }
            .frame(height: 247)

            HStack(alignment: .top, spacing: 14) {
                memory
                thermals
                storage
            }
            CorePanel(monitor: monitor)
        }
    }

    private var activity: some View {
        Surface(tint: Ink.aqua) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CardTitle(name: "System activity", symbol: "waveform.path.ecg", color: Ink.aqua)
                    Spacer()
                    RangePicker(monitor: monitor)
                }
                HStack(alignment: .bottom, spacing: 24) {
                    activityValue("CPU", color: Ink.aqua, value: frame?.system.cpuPercent)
                    Rectangle().fill(.white.opacity(0.095)).frame(width: 1, height: 30)
                    activityValue("GPU", color: Ink.lilac, value: frame?.hardware.gpuPercent)
                }
                .padding(.vertical, 14)
                Spacer(minLength: 4)
                HistoryChart(frames: monitor.history, span: monitor.span,
                             traces: [.cpu, .gpu], unit: "%", ceiling: 100, height: 88)
            }.frame(height: 211)
        }
    }

    private func activityValue(_ label: String, color: Color, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Legend(text: label, color: color)
            LargeValue(value: number(value), unit: "%", size: 32)
        }
        .accessibilityElement(children: .combine)
    }

    private var power: some View {
        Surface(tint: Ink.amber) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CardTitle(name: "Power draw", symbol: "bolt.fill", color: Ink.amber)
                    Spacer()
                    Button { monitor.page = .power } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Ink.muted)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open power and thermals")
                }
                HStack(alignment: .bottom, spacing: 15) {
                    powerValue("Whole Mac", color: Ink.sky, value: frame?.hardware.systemWatts)
                    Rectangle().fill(.white.opacity(0.095)).frame(width: 1, height: 29)
                    powerValue("Compute", color: Ink.amber, value: frame?.computeWatts)
                }
                .padding(.top, 13)
                powerMix.padding(.vertical, 12)
                Spacer(minLength: 3)
                VStack(spacing: 9) {
                    ForEach([Trace.cpuPower, .gpuPower, .anePower]) { trace in
                        HStack {
                            Legend(text: trace.name, color: trace.color)
                            Spacer()
                            Text(watts(frame.flatMap(trace.read)))
                                .foregroundStyle(Ink.text)
                                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                    }
                }
            }.frame(height: 211)
        }
    }

    private func powerValue(_ label: String, color: Color, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Legend(text: label, color: color)
            LargeValue(value: number(value, 1), unit: "W", size: 28)
        }
        .accessibilityElement(children: .combine)
    }

    private var powerMix: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.075))
                if let frame, let total = frame.computeWatts, total > 0 {
                    HStack(spacing: 0) {
                        ForEach([Trace.cpuPower, .gpuPower, .anePower]) { trace in
                            Rectangle().fill(trace.color)
                                .frame(width: geometry.size.width * max(0, trace.read(frame) ?? 0) / total)
                        }
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private var memory: some View {
        SummaryLink(title: frame?.system.memoryLabel ?? "Memory", symbol: "memorychip", tint: Ink.sky,
                    destination: { monitor.page = .memory }) {
            let system = frame.flatMap { $0.system.memoryTotal > 0 ? $0.system : nil }
            LargeValue(value: system.map { bytes($0.memoryUsed, memory: true) } ?? "—", size: 27)
            Spacer(minLength: 5)
            Meter(percent: frame?.memoryPercent, color: Ink.sky)
            if let system {
                detail("of \(bytes(system.memoryTotal, memory: true)) · \(system.pressure.lowercased()) pressure")
            } else {
                detail("Memory usage unavailable")
            }
        }
    }

    private var thermals: some View {
        SummaryLink(title: "Thermals", symbol: "thermometer.medium", tint: Ink.coral,
                    destination: { monitor.page = .power }) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                thermalValue("CPU", celsius: frame?.hardware.cpuCelsius, color: Ink.aqua)
                Spacer(minLength: 0)
                thermalValue("GPU", celsius: frame?.hardware.gpuCelsius, color: Ink.lilac)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
    }

    private func thermalValue(_ label: String, celsius: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LargeValue(value: number(celsius, 1), unit: "°C", size: 25)
            Legend(text: label, color: color)
        }
        .accessibilityElement(children: .combine)
    }

    private var storage: some View {
        SummaryLink(title: "Storage", symbol: "internaldrive", tint: Ink.lime,
                    destination: { monitor.page = .storage }) {
            let used = startupDisk.map { $0.total - min($0.available, $0.total) }
            LargeValue(value: used.map { bytes($0) } ?? "—", size: 27)
            Spacer(minLength: 5)
            Meter(percent: startupDisk.flatMap { disk in
                disk.total == 0 ? nil : 100 * (1 - Double(disk.available) / Double(disk.total))
            }, color: Ink.lime)
            detail(startupDisk.map { "Used · \(bytes($0.available)) available" } ?? "Startup disk unavailable")
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted)
            .lineLimit(1).minimumScaleFactor(0.85)
    }
}

private struct SummaryLink<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let destination: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: destination) {
            Surface(tint: tint) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        CardTitle(name: title, symbol: symbol, color: tint)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(hovered ? tint : Ink.faint)
                            .accessibilityHidden(true)
                    }.padding(.bottom, 3)
                    content()
                }.frame(height: 105, alignment: .top)
            }
            .contentShape(RoundedRectangle(cornerRadius: 19))
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(tint.opacity(hovered ? 0.45 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }
}
