import SwiftUI
import AppKit

struct Dashboard: View {
    @ObservedObject var monitor: Monitor
    private let icon = NSImage(named: NSImage.applicationIconName)
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 203)
            Rectangle().fill(.white.opacity(0.09)).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.horizontal, 28).padding(.top, 33).padding(.bottom, 23)
                if monitor.page == .processes {
                    ProcessesPage(monitor: monitor)
                        .padding(.horizontal, 28).padding(.bottom, 18)
                } else {
                    ScrollView {
                        Group {
                            if monitor.page == .overview {
                                OverviewPage(monitor: monitor)
                            } else {
                                DetailPage(monitor: monitor)
                            }
                        }.padding(.horizontal, 28).padding(.bottom, 26)
                    }.id(monitor.page)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background {
            ZStack {
                Ink.base
                RadialGradient(colors: [Ink.aqua.opacity(0.065), .clear], center: .init(x: 0.49, y: 0.04), startRadius: 1, endRadius: 550)
                RadialGradient(colors: [Ink.lilac.opacity(0.08), .clear], center: .init(x: 0.98, y: 0.18), startRadius: 0, endRadius: 540)
            }
        }
        .foregroundStyle(Ink.text).preferredColorScheme(.dark).tint(Ink.aqua)
        .ignoresSafeArea()
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let icon { Image(nsImage: icon).resizable().frame(width: 46, height: 46) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Silica").font(.system(size: 23, weight: .semibold, design: .rounded))
                    Text("System monitor").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted)
                }
            }.padding(.horizontal, 16).padding(.top, 49).padding(.bottom, 32)
            VStack(alignment: .leading, spacing: 3) {
                navButton(.overview)
                navButton(.processes)
                sidebarLabel("Compute")
                ForEach([Page.processor, .graphics, .neural]) { navButton($0) }
                sidebarLabel("System")
                ForEach([Page.memory, .storage, .power]) { navButton($0) }
            }.padding(.horizontal, 12)
            Spacer(minLength: 25)
            if let frame = monitor.latest {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: frame.system.model.hasPrefix("MacBook") ? "laptopcomputer" : "desktopcomputer").foregroundStyle(Ink.muted)
                        Text(frame.system.model).font(.system(size: 12, weight: .semibold))
                    }
                    Text("Uptime  \(uptime(frame.system.uptime))")
                        .font(.system(size: 11)).foregroundStyle(Ink.muted).monospacedDigit()
                }.padding(.horizontal, 20).padding(.top, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.075)).frame(height: 1).padding(.horizontal, 19) }
                    .padding(.bottom, 23)
            }
        }.frame(maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.133, blue: 0.169), Color(red: 0.065, green: 0.086, blue: 0.122), Color(red: 0.07, green: 0.092, blue: 0.128)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
    private func sidebarLabel(_ name: String) -> some View {
        Text(name.uppercased())
            .font(.system(size: 10, weight: .semibold)).tracking(1.25).foregroundStyle(Ink.faint)
            .padding(.leading, 12).padding(.top, 23).padding(.bottom, 6)
    }
    private func navButton(_ page: Page) -> some View {
        let selected = monitor.page == page
        return Button { monitor.page = page } label: {
            HStack(spacing: 12) {
                Image(systemName: page.symbol).frame(width: 17).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? Ink.aqua : Ink.muted)
                Text(page.rawValue).font(.system(size: 13, weight: selected ? .semibold : .medium)).fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(selected ? Ink.text : Ink.muted)
                Spacer()
            }.padding(.horizontal, 12).frame(height: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 11).fill(Ink.aqua.opacity(0.11))
                        .silicaGlass(tint: Ink.aqua.opacity(0.18), in: RoundedRectangle(cornerRadius: 11))
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                Text(monitor.page == .overview ? "System overview" : monitor.page.rawValue)
                    .font(.system(size: 33, weight: .semibold, design: .rounded)).tracking(-0.8)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 12)
            HStack(spacing: 7) {
                Menu {
                    ForEach(monitor.page == .processes ? [3.0, 5.0] : [1.0, 2.0, 5.0], id: \.self) { interval in
                        Button { monitor.setInterval(interval) } label: {
                            if monitor.displayedInterval == interval {
                                Label("Every \(Int(interval))s", systemImage: "checkmark")
                            } else { Text("Every \(Int(interval))s") }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                        Text("Every \(Int(monitor.displayedInterval))s")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                        .padding(.horizontal, 11).frame(height: 31)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .silicaGlass(in: Capsule()).help("Change sampling interval")
                    .accessibilityLabel("Sampling interval, \(Int(monitor.displayedInterval)) seconds")
                Button { monitor.togglePause() } label: {
                    HStack(spacing: 7) {
                        Circle().fill(monitor.paused ? Ink.amber : Ink.aqua).frame(width: 6, height: 6)
                        Text(monitor.paused ? "Paused" : "Live")
                        Image(systemName: monitor.paused ? "play.fill" : "pause.fill").font(.system(size: 8))
                    }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 11).frame(height: 31)
                }.buttonStyle(.plain).silicaGlass(tint: (monitor.paused ? Ink.amber : Ink.aqua).opacity(0.14), regular: true, in: Capsule())
                    .help(monitor.paused ? "Resume monitoring (⌘.)" : "Pause monitoring (⌘.)")
                    .accessibilityLabel(monitor.paused ? "Resume monitoring" : "Pause monitoring")
            }
        }
    }
    private var subtitle: String {
        guard let s = monitor.latest?.system else { return "Reading hardware sensors…" }
        switch monitor.page {
        case .overview:
            let ram = s.memoryTotal > 0 ? "   ·   \(number(Double(s.memoryTotal) / pow(1024.0, 3))) GB \(s.memoryLabel.lowercased())" : ""
            return "\(s.chip)   ·   \(s.cores.count)-core CPU\(ram)"
        case .processes: return "Resource usage by application and background service"
        case .processor: return "\(s.chip)   ·   \(s.cores.count) CPU cores"
        case .graphics: return s.isAppleSilicon ? "\(s.chip)   ·   Integrated GPU" : "\(s.model)   ·   GPU activity"
        case .neural: return s.isAppleSilicon ? "\(s.chip)   ·   Apple Neural Engine" : "Neural Engine readings require Apple silicon"
        case .memory: return "\(s.chip)   ·   \(s.memoryLabel)"
        case .storage: return "\(s.model)   ·   Local volumes"
        case .power: return "\(s.chip)   ·   Hardware sensors"
        }
    }
    private func uptime(_ value: TimeInterval) -> String {
        let minutes = Int(max(0, value)) / 60
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

struct CorePanel: View {
    @ObservedObject var monitor: Monitor
    var body: some View {
        let cores = monitor.latest?.system.cores ?? []
        let groups = cores.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        Surface(tint: Ink.aqua) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardTitle(name: "CPU cores", symbol: "cpu", color: Ink.aqua)
                    Spacer()
                    Text("\(cores.count) cores").font(.caption).foregroundStyle(Ink.muted)
                }
                if groups.isEmpty { Text("Waiting for core counters…").font(.caption).foregroundStyle(Ink.muted) }
                let columnCounts = groups.map { group in max(2, min(6, Int(ceil(Double(cores.filter { $0.group == group }.count) / 2)))) }
                let totalColumns = max(1, columnCounts.reduce(0, +))
                let rows = zip(groups, columnCounts).map { group, count in Int(ceil(Double(cores.filter { $0.group == group }.count) / Double(count))) }.max() ?? 0
                GeometryReader { proxy in
                    HStack(alignment: .top, spacing: 17) {
                        ForEach(groups, id: \.self) { group in
                            let members = cores.filter { $0.group == group }
                            let columns = max(2, min(6, Int(ceil(Double(members.count) / 2))))
                            let color = group == groups.first ? Ink.aqua : Ink.sky
                            VStack(alignment: .leading, spacing: 7) {
                                Text(group + " cores").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 30), spacing: 6), count: columns), spacing: 5) {
                                    ForEach(members, id: \.index) { core in
                                        VStack(spacing: 5) {
                                            HStack(spacing: 2) {
                                                Text(String(format: "%02d", core.index + 1)).foregroundStyle(Ink.muted)
                                                Spacer(minLength: 0)
                                                Text(percent(core.percent)).foregroundStyle(Ink.text)
                                            }.font(.system(size: 10, weight: .medium, design: .monospaced)).minimumScaleFactor(0.68)
                                            Meter(percent: core.percent, color: color, height: 3)
                                        }.padding(.horizontal, 6).padding(.vertical, 6)
                                        .background(color.opacity(0.045 + 0.12 * (core.percent ?? 0) / 100), in: RoundedRectangle(cornerRadius: 5))
                                        .help("Core \(core.index + 1) · \(group) · \(percent(core.percent)) utilization")
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel("\(group) core \(core.index + 1), \(percent(core.percent))")
                                    }
                                }
                            }.frame(width: max(0, proxy.size.width - 17 * CGFloat(max(0, groups.count - 1))) * CGFloat(columns) / CGFloat(totalColumns))
                        }
                    }
                }.frame(height: groups.isEmpty ? 0 : 20 + CGFloat(rows) * 36)
            }
        }
    }
}
