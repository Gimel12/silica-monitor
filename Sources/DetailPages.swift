import SwiftUI

struct DetailPage: View {
    @ObservedObject var monitor: Monitor
    private var latest: Frame? { monitor.latest }
    private var system: SystemSample? { latest?.system }
    private var hardware: HardwareSample? { latest?.hardware }
    private var missing: String {
        guard let latest, monitor.history.dropLast().last?.run == latest.run else { return "Sampling…" }
        return "Unavailable"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch monitor.page {
            case .processor: processor
            case .graphics: graphics
            case .neural: neural
            case .memory: memory
            case .storage: storage
            case .power: power
            case .overview, .processes: EmptyView()
            }
        }
    }

    private var processor: some View {
        let busiest = system?.cores.filter { $0.percent != nil }.max { ($0.percent ?? 0) < ($1.percent ?? 0) }
        return Group {
            DetailChart(monitor: monitor, title: "CPU utilization", symbol: "cpu", traces: [.cpu],
                        unit: "%", ceiling: 100, headline: latest?.system.cpuPercent.map { percent($0) } ?? missing,
                        subtitle: "Across all cores")
            HStack(alignment: .top, spacing: 12) {
                Readout(label: "CPU power", value: hardware?.cpuWatts.map { watts($0) } ?? missing,
                        color: Ink.aqua, symbol: "bolt", detail: "Recent average draw")
                Readout(label: "CPU temperature", value: hardware?.cpuCelsius.map { temperature($0) } ?? missing,
                        color: Ink.coral, symbol: "thermometer.medium", detail: "Average across CPU sensors")
                Readout(label: "Busiest core", value: busiest.map { "Core \($0.index + 1)" } ?? missing,
                        color: Ink.sky, symbol: "chart.bar.xaxis",
                        detail: busiest.map { "\($0.group) · \(percent($0.percent)) busy" } ?? "")
            }
            CorePanel(monitor: monitor)
        }
    }

    private var graphics: some View {
        Group {
            DetailChart(monitor: monitor, title: "GPU utilization", symbol: "square.3.layers.3d", traces: [.gpu],
                        unit: "%", ceiling: 100, headline: hardware?.gpuPercent.map { percent($0) } ?? missing,
                        subtitle: "GPU device activity")
            HStack(alignment: .top, spacing: 12) {
                Readout(label: "GPU power", value: hardware?.gpuWatts.map { watts($0) } ?? missing,
                        color: Ink.lilac, symbol: "bolt", detail: "Recent average draw")
                Readout(label: "GPU temperature", value: hardware?.gpuCelsius.map { temperature($0) } ?? missing,
                        color: Ink.coral, symbol: "thermometer.medium", detail: "Average across GPU sensors")
            }
            DetailChart(monitor: monitor, title: "GPU power history", symbol: "waveform.path.ecg",
                        traces: [.gpuPower], unit: "W", height: 92, showRange: false)
        }
    }

    private var neural: some View {
        Group {
            DetailChart(monitor: monitor, title: "Neural Engine power", symbol: Page.neural.symbol,
                        traces: [.anePower], unit: "W", headline: hardware?.aneWatts.map { watts($0) } ?? missing,
                        subtitle: "Recent average draw")
            if let utilization = hardware?.anePercent {
                DetailChart(monitor: monitor, title: "Neural Engine utilization", symbol: "chart.line.uptrend.xyaxis",
                            traces: [Trace(name: "Neural Engine", color: Ink.amber, read: { $0.hardware.anePercent })],
                            unit: "%", ceiling: 100, headline: percent(utilization), height: 92, showRange: false)
            } else {
                Surface(tint: Ink.amber) {
                    VStack(alignment: .leading, spacing: 9) {
                        CardTitle(name: "Utilization", symbol: "gauge.with.dots.needle.33percent", color: Ink.amber)
                        Text(missing == "Sampling…" ? "Checking available counters…" : "A utilization percentage is unavailable on this Mac. The chart shows the Neural Engine’s recent average power draw.")
                            .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var memory: some View {
        let memory = system.flatMap { $0.memoryTotal > 0 ? $0 : nil }
        let used = memory.map { bytes($0.memoryUsed, memory: true) }
        let total = memory.map { bytes($0.memoryTotal, memory: true) }
        let memoryTrace = Trace(name: "Used", color: Ink.sky) { frame in
            guard frame.system.memoryTotal > 0 else { return nil }
            return Double(frame.system.memoryUsed) / 1_073_741_824
        }
        return Group {
            DetailChart(monitor: monitor, title: "Memory used", symbol: "memorychip", traces: [memoryTrace],
                        unit: "GB", ceiling: memory.map { Double($0.memoryTotal) / 1_073_741_824 },
                        headline: used ?? missing, subtitle: total.map { "of \($0) \(system?.memoryLabel.lowercased() ?? "memory")" } ?? "")
            HStack(alignment: .top, spacing: 12) {
                Readout(label: "Wired", value: memory.map { bytes($0.memoryWired, memory: true) } ?? missing,
                        color: Ink.sky, symbol: "lock", detail: "Held in RAM by macOS")
                Readout(label: "Compressed", value: memory.map { bytes($0.memoryCompressed, memory: true) } ?? missing,
                        color: Ink.lilac, symbol: "arrow.down.right.and.arrow.up.left", detail: "RAM holding compressed pages")
                Readout(label: "Swap used", value: system.map { bytes($0.swapUsed, memory: true) } ?? missing,
                        color: Ink.amber, symbol: "arrow.left.arrow.right", detail: "Pages stored on disk")
            }
            Surface(tint: Ink.sky) {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle(name: "Memory pressure", symbol: "gauge.with.dots.needle.33percent", color: Ink.sky)
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        LargeValue(value: system?.pressure ?? missing, size: 27)
                        Text(pressureDescription).font(.callout).foregroundStyle(Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var pressureDescription: String {
        switch system?.pressure {
        case "Normal": return "macOS is meeting current memory demand."
        case "Warning": return "macOS reports elevated memory demand."
        case "Critical": return "macOS reports critical memory pressure."
        default: return ""
        }
    }

    private var storage: some View {
        let volumes = system?.volumes ?? []
        let reads = Trace(name: "Read", color: Ink.aqua) { $0.system.diskReadBps.map { $0 / 1_000_000 } }
        let writes = Trace(name: "Write", color: Ink.sky) { $0.system.diskWriteBps.map { $0 / 1_000_000 } }
        return Group {
            ForEach(volumes, id: \.path) { volume in
                Surface(tint: Ink.lime) {
                    VStack(alignment: .leading, spacing: 13) {
                        HStack {
                            CardTitle(name: volume.name, symbol: volume.path == "/" ? "internaldrive" : "externaldrive",
                                      color: Ink.lime)
                            Spacer()
                            Text(volume.path == "/" ? "Startup disk" : volume.path)
                                .font(.caption).foregroundStyle(Ink.muted).lineLimit(1)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            LargeValue(value: bytes(volume.total - volume.available), size: 28)
                            Text("used of \(bytes(volume.total))").font(.callout).foregroundStyle(Ink.muted)
                        }
                        Meter(percent: 100 * (1 - Double(volume.available) / Double(volume.total)), color: Ink.lime, height: 8)
                        Text("\(bytes(volume.available)) available")
                            .font(.caption).foregroundStyle(Ink.muted).monospacedDigit()
                    }
                }
            }
            if volumes.isEmpty {
                Surface(tint: Ink.lime) {
                    Text(latest == nil ? "Sampling storage…" : "Local volume capacity is unavailable.")
                        .font(.callout).foregroundStyle(Ink.muted)
                }
            }
            DetailChart(monitor: monitor, title: "Disk activity", symbol: "chart.line.uptrend.xyaxis",
                        traces: [reads, writes], unit: "MB/s",
                        summary: ["Read": speed(system?.diskReadBps), "Write": speed(system?.diskWriteBps)])
            Text("For APFS volumes, available space is shared with other volumes in the same container. Disk activity includes all local block storage devices.")
                .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var power: some View {
        let total = Trace(name: "System", color: Ink.coral) { $0.hardware.systemWatts }
        let compute = Trace(name: "Compute", color: Ink.amber) { $0.computeWatts }
        let cpuTemperature = Trace(name: "CPU", color: Ink.aqua) { $0.hardware.cpuCelsius }
        let gpuTemperature = Trace(name: "GPU", color: Ink.lilac) { $0.hardware.gpuCelsius }
        return Group {
            DetailChart(monitor: monitor, title: "Power draw", symbol: "bolt",
                        traces: [total, compute], unit: "W",
                        summary: ["System": watts(hardware?.systemWatts), "Compute": watts(latest?.computeWatts)],
                        note: "System measures power across the Mac. Compute adds CPU, GPU, and Neural Engine power.")
            if let battery = latest?.battery, battery.percent != nil || battery.flowWatts != nil {
                HStack(alignment: .top, spacing: 12) {
                    Readout(label: "Battery level", value: battery.percent.map { percent($0) } ?? missing,
                            color: Ink.lime, symbol: "battery.75percent", detail: battery.source)
                    Readout(label: "Battery flow", value: battery.flowWatts.map(signedWatts) ?? missing,
                            color: Ink.amber, symbol: "battery.100percent.bolt",
                            detail: battery.flowWatts.map { $0 < 0 ? "Power leaving the battery" : ($0 > 0 ? "Power entering the battery" : "No net flow") } ?? "")
                }
            }
            DetailChart(monitor: monitor, title: "Component power", symbol: "cpu",
                        traces: [.cpuPower, .gpuPower, .anePower], unit: "W",
                        summary: ["CPU": watts(hardware?.cpuWatts), "GPU": watts(hardware?.gpuWatts),
                                  "Neural Engine": watts(hardware?.aneWatts)],
                        height: 90, showRange: false)
            DetailChart(monitor: monitor, title: "Temperatures", symbol: "thermometer.medium",
                        traces: [cpuTemperature, gpuTemperature], unit: "°C",
                        summary: ["CPU": temperature(hardware?.cpuCelsius), "GPU": temperature(hardware?.gpuCelsius)],
                        note: "Each line averages the available sensors for that component.", height: 90, showRange: false)
        }
    }

    private func signedWatts(_ value: Double) -> String {
        let sign = value > 0 ? "+" : (value < 0 ? "−" : "")
        return sign + watts(abs(value))
    }
}

private struct DetailChart: View {
    @ObservedObject var monitor: Monitor
    let title: String
    let symbol: String
    let traces: [Trace]
    let unit: String
    var ceiling: Double? = nil
    var headline: String? = nil
    var subtitle = ""
    var summary: [String: String] = [:]
    var note = ""
    var height: CGFloat = 128
    var showRange = true

    var body: some View {
        Surface(tint: traces.first?.color ?? Ink.sky) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    CardTitle(name: title, symbol: symbol, color: traces.first?.color ?? Ink.sky)
                    Spacer()
                    if showRange { RangePicker(monitor: monitor) }
                }
                if let headline {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        LargeValue(value: headline, size: 33)
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.callout).foregroundStyle(Ink.muted)
                        }
                    }
                }
                if !summary.isEmpty {
                    HStack(spacing: 18) {
                        ForEach(traces) { trace in
                            Legend(text: "\(trace.name)  \(summary[trace.name] ?? "—")", color: trace.color)
                        }
                    }.monospacedDigit()
                }
                HistoryChart(frames: monitor.history, span: monitor.span, traces: traces, unit: unit,
                             ceiling: ceiling, height: height)
                if !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
