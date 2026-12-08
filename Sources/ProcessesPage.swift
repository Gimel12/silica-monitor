import AppKit
import SwiftUI

struct ProcessesPage: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        // System readings arrive more often than the process snapshot. Keep table
        // sorting and row layout tied to fresh process counters.
        ProcessBrowser(snapshot: monitor.processSnapshot, paused: monitor.paused)
            .equatable()
    }
}

private enum ProcessScope: String, CaseIterable {
    case all = "All", apps = "Apps", services = "Services"

    func includes(_ row: ProcessReading) -> Bool {
        switch self {
        case .all: return true
        case .apps: return row.isApp
        case .services: return !row.isApp
        }
    }
}

private enum PowerBasis: String, CaseIterable {
    case available = "Best available"
    case cpu = "CPU only"

    func watts(_ row: ProcessReading) -> Double? {
        self == .available ? row.computeWatts ?? row.cpuWatts : row.cpuWatts
    }

    func scope(_ row: ProcessReading) -> String? {
        if self == .available && row.computeWatts != nil { return "Compute" }
        return row.cpuWatts != nil ? "CPU only" : nil
    }
}

private enum ProcessColumn: String, CaseIterable, Identifiable {
    case name = "Name", power = "Power", cpu = "CPU", memory = "Memory", gpu = "GPU time", disk = "Disk I/O"
    var id: Self { self }
    static let leaders: [Self] = [.power, .cpu, .memory, .gpu]

    var tint: Color {
        switch self {
        case .name: return Ink.text
        case .power: return Ink.amber
        case .cpu: return Ink.aqua
        case .memory: return Ink.sky
        case .gpu: return Ink.lilac
        case .disk: return Ink.lime
        }
    }
    var symbol: String {
        switch self {
        case .name: return "square.grid.2x2"
        case .power: return "bolt.fill"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .gpu: return "square.3.layers.3d"
        case .disk: return "internaldrive"
        }
    }
    var definition: String {
        switch self {
        case .name: return "App or background service. Identifiable helpers are grouped with their app."
        case .power: return "Compute includes CPU, GPU and Neural Engine energy when macOS attributes a complete group to one entry. CPU only uses the process CPU energy counter. Choose CPU only to compare entries on the same basis."
        case .cpu: return "100% represents one logical CPU core. Multiple threads can use more than 100%."
        case .memory: return "Physical memory footprint where available. Protected processes can report resident memory instead."
        case .gpu: return "GPU command time across reported queues, in milliseconds per second. Concurrent queues can exceed 1,000 ms/s."
        case .disk: return "Combined bytes read and written per second, as reported by macOS per-process accounting."
        }
    }

    func value(_ row: ProcessReading, basis: PowerBasis) -> Double? {
        switch self {
        case .name: return nil
        case .power: return basis.watts(row)
        case .cpu: return row.cpuPercent
        case .memory: return row.memoryBytes.map(Double.init)
        case .gpu: return row.gpuMillisecondsPerSecond
        case .disk:
            guard let read = row.diskReadBps, let write = row.diskWriteBps else { return nil }
            return read + write
        }
    }

    func formatted(_ row: ProcessReading?, basis: PowerBasis) -> String {
        guard let row else { return "—" }
        if self == .name { return row.name }
        guard let amount = value(row, basis: basis) else { return "—" }
        switch self {
        case .name: return row.name
        case .power:
            if amount > 0 && amount < 0.001 { return "<1 mW" }
            return watts(amount)
        case .cpu:
            if amount > 0 && amount < 0.1 { return "<0.1%" }
            return "\(number(amount, amount > 0 && amount < 100 ? 1 : 0))%"
        case .memory: return row.memoryBytes.map { bytes($0, memory: true) } ?? "—"
        case .gpu:
            if amount > 0 && amount < 0.1 { return "<0.1 ms/s" }
            return "\(number(amount, amount > 0 && amount < 10 ? 1 : 0)) ms/s"
        case .disk: return speed(amount)
        }
    }
}

private struct ProcessBrowser: View, Equatable {
    let snapshot: ProcessSnapshot?
    let paused: Bool
    @State private var scope: ProcessScope = .all
    @State private var search = ""
    @State private var sort: ProcessColumn = .power
    @State private var powerBasis = PowerBasis.available
    @State private var ascending = false
    @State private var selectedSort = false
    @State private var showDefinitions = false
    @FocusState private var searchFocused: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot?.date == rhs.snapshot?.date && lhs.paused == rhs.paused
    }

    private var matching: [ProcessReading] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return snapshot?.rows.filter { scope.includes($0) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) } ?? []
    }

    private func choose(_ column: ProcessColumn, toggle: Bool) {
        if toggle && sort == column && selectedSort {
            ascending.toggle()
        } else {
            ascending = column == .name
        }
        sort = column
        selectedSort = true
    }

    private func sorted(_ rows: [ProcessReading], by column: ProcessColumn) -> [ProcessReading] {
        rows.sorted { left, right in
            if column != .name {
                let lhs = column.value(left, basis: powerBasis), rhs = column.value(right, basis: powerBasis)
                if let lhs, let rhs, lhs != rhs { return ascending ? lhs < rhs : lhs > rhs }
                if lhs == nil && rhs != nil { return false }
                if lhs != nil && rhs == nil { return true }
            }
            let names = left.name.localizedStandardCompare(right.name)
            if names == .orderedSame { return left.id < right.id }
            return column == .name && !ascending ? names == .orderedDescending : names == .orderedAscending
        }
    }

    var body: some View {
        let filtered = matching
        let column = !selectedSort && !(snapshot?.rows.contains(where: { powerBasis.watts($0) != nil }) ?? false) ? ProcessColumn.cpu : sort
        let rows = sorted(filtered, by: column)
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                ForEach(ProcessColumn.leaders) { metric in
                    leaderCard(metric, row: highest(metric, in: filtered), active: column == metric && !ascending)
                }
            }
            Surface(tint: Ink.aqua, padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    toolbar.padding(.horizontal, 14).padding(.vertical, 11)
                    GeometryReader { geometry in
                        let widths = ProcessWidths(total: geometry.size.width)
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                ForEach(ProcessColumn.allCases) { metric in
                                    Button {
                                        if metric == column && !selectedSort {
                                            sort = column
                                            selectedSort = true
                                            ascending.toggle()
                                        } else { choose(metric, toggle: true) }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(metric.rawValue).lineLimit(1)
                                            if column == metric {
                                                Image(systemName: ascending ? "chevron.up" : "chevron.down")
                                                    .font(.system(size: 8, weight: .bold))
                                            }
                                        }
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(column == metric ? metric.tint : Ink.muted)
                                        .frame(width: widths.width(metric), height: 32, alignment: metric == .name ? .leading : .trailing)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel("Sort by \(metric.rawValue)")
                                        .accessibilityValue(column == metric ? (ascending ? "Ascending" : "Descending") : "")
                                        .help(metric.definition)
                                }
                            }
                            .padding(.horizontal, ProcessWidths.inset)
                            .frame(maxWidth: .infinity)
                            .background(.white.opacity(0.035))
                            if rows.isEmpty {
                                emptyState
                            } else {
                                ScrollViewReader { reader in
                                    ScrollView {
                                        LazyVStack(spacing: 0) {
                                            ForEach(rows) { row in
                                                ProcessLine(row: row, widths: widths, active: column, powerBasis: powerBasis)
                                                    .id(row.id)
                                            }
                                        }
                                    }
                                    .onChange(of: sort) { _, _ in if let first = rows.first { reader.scrollTo(first.id, anchor: .top) } }
                                    .onChange(of: ascending) { _, _ in if let first = rows.first { reader.scrollTo(first.id, anchor: .top) } }
                                    .onChange(of: powerBasis) { _, _ in if let first = rows.first { reader.scrollTo(first.id, anchor: .top) } }
                                    .onChange(of: scope) { _, _ in if let first = rows.first { reader.scrollTo(first.id, anchor: .top) } }
                                    .onChange(of: search) { _, _ in if let first = rows.first { reader.scrollTo(first.id, anchor: .top) } }
                                }
                            }
                        }
                    }
                    Rectangle().fill(.white.opacity(0.085)).frame(height: 1)
                    footer(rows.count)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func highest(_ metric: ProcessColumn, in rows: [ProcessReading]) -> ProcessReading? {
        var result: ProcessReading?
        var peak = -Double.infinity
        for row in rows {
            guard let value = metric.value(row, basis: powerBasis) else { continue }
            if value > peak || (value == peak && row.id < (result?.id ?? row.id)) {
                result = row
                peak = value
            }
        }
        return result
    }

    private func leaderCard(_ metric: ProcessColumn, row: ProcessReading?, active: Bool) -> some View {
        let title = row.map { (metric.value($0, basis: powerBasis) ?? 0) > 0 ? $0.name : "Idle" } ?? (snapshot == nil ? "Awaiting counters" : "No reading")
        return Button { choose(metric, toggle: false) } label: {
            Surface(tint: metric.tint, padding: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        Image(systemName: metric.symbol).foregroundStyle(metric.tint)
                        Text("Top " + (metric == .cpu ? "CPU" : metric == .gpu ? "GPU time" : metric.rawValue.lowercased()))
                            .foregroundStyle(Ink.muted).lineLimit(1)
                    }.font(.system(size: 11, weight: .semibold))
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        LargeValue(value: metric.formatted(row, basis: powerBasis), size: 23)
                        if metric == .power, let scope = row.flatMap(powerBasis.scope) {
                            Text(scope).font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Ink.amber).lineLimit(1).fixedSize()
                        }
                    }
                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(metric.tint.opacity(active ? 0.35 : 0)) }
            .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }.buttonStyle(.plain)
            .help("\(title) · \(metric.formatted(row, basis: powerBasis))\nShow highest \(metric.rawValue.lowercased()) first")
            .accessibilityLabel("Top \(metric.rawValue), \(title), \(metric.formatted(row, basis: powerBasis)). Sort highest first")
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Ink.muted)
                TextField("Search apps and services", text: $search)
                    .textFieldStyle(.plain).focused($searchFocused).font(.system(size: 12))
                    .accessibilityLabel("Search apps and services")
                if !search.isEmpty {
                    Button { search = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 10).frame(height: 31)
                .frame(maxWidth: 280)
                .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused ? Ink.aqua.opacity(0.55) : .white.opacity(0.10)) }
            Spacer(minLength: 4)
            Menu {
                Picker("Power basis", selection: $powerBasis) {
                    ForEach(PowerBasis.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "bolt").foregroundStyle(Ink.amber)
                    Text(powerBasis.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 8))
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted)
                    .padding(.horizontal, 8).frame(height: 26)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Power basis, \(powerBasis.rawValue)")
            .help("Choose attributed compute power when available, or compare only CPU power.")
            .onChange(of: powerBasis) { _, _ in choose(.power, toggle: false) }
            HStack(spacing: 2) {
                ForEach(ProcessScope.allCases, id: \.self) { item in
                    Button { scope = item } label: {
                        Text(item.rawValue).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(scope == item ? Ink.text : Ink.muted)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(scope == item ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Show \(item == .all ? "all apps and services" : item.rawValue.lowercased())")
                        .accessibilityAddTraits(scope == item ? .isSelected : [])
                }
            }.padding(3).background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 8) {
            if snapshot == nil && !paused {
                ProgressView().controlSize(.small)
                Text("Reading running processes…")
            } else {
                Image(systemName: paused && snapshot == nil ? "pause.circle" : "magnifyingglass")
                    .font(.system(size: 21))
                Text(paused && snapshot == nil ? "Resume monitoring to see running processes." : "No matching apps or services.")
                if !search.isEmpty {
                    Button("Clear search") { search = "" }.buttonStyle(.plain).foregroundStyle(Ink.aqua)
                }
            }
        }.font(.callout).foregroundStyle(Ink.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footer(_ count: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(count) \(count == 1 ? "entry" : "entries")")
            Spacer()
            if let snap = snapshot {
                Text("Compute · \(snap.rows.filter { $0.computeWatts != nil }.count) entries     CPU energy · \(snap.energyAccessibleCount)/\(snap.processCount) processes")
                    .lineLimit(1)
            }
            Button { showDefinitions.toggle() } label: {
                Image(systemName: "info.circle").font(.system(size: 13))
            }.buttonStyle(.plain).help("How resource usage is measured")
                .accessibilityLabel("How resource usage is measured")
                .popover(isPresented: $showDefinitions, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("About these readings").font(.headline)
                        ForEach(ProcessColumn.allCases.filter { $0 != .name }) { metric in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(metric.rawValue).font(.caption.weight(.semibold)).foregroundStyle(metric.tint)
                                Text(metric.definition).font(.caption)
                            }
                        }
                        Text("A dash means the counter is unavailable or still sampling. Apps include identifiable helper processes.").font(.caption).foregroundStyle(Ink.muted)
                    }.fixedSize(horizontal: false, vertical: true).padding(16).frame(width: 315)
                        .preferredColorScheme(.dark)
                }
        }.font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.muted)
            .padding(.horizontal, 14).frame(height: 33)
    }
}

private struct ProcessWidths {
    static let inset: CGFloat = 14
    let total: CGFloat

    func width(_ column: ProcessColumn) -> CGFloat {
        let available = max(0, total - 2 * Self.inset - 5 * 8 - 14) // leave room for scroll indicators
        let numeric = min(105, available * 0.125)
        switch column {
        case .name: return max(70, available - 5 * numeric)
        default: return numeric
        }
    }
}

private struct ProcessLine: View {
    let row: ProcessReading
    let widths: ProcessWidths
    let active: ProcessColumn
    let powerBasis: PowerBasis
    @State private var hovered = false
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 9) {
                if let path = row.bundlePath, row.isApp {
                    Image(nsImage: AppIcons.icon(path))
                        .resizable().interpolation(.high).frame(width: 26, height: 26)
                } else {
                    Image(systemName: row.isApp ? "app.dashed" : "gearshape.2")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(row.isApp ? Ink.sky : Ink.muted)
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                    Text(kind).font(.system(size: 10)).foregroundStyle(Ink.faint).lineLimit(1)
                }
            }.frame(width: widths.width(.name), alignment: .leading)
                .help(row.name + " · " + kind)
            ForEach(ProcessColumn.allCases.dropFirst()) { metric in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(metric.formatted(row, basis: powerBasis))
                        .font(.system(size: 12, weight: active == metric ? .semibold : .regular, design: .rounded)).monospacedDigit()
                        .foregroundStyle(metric.value(row, basis: powerBasis) == nil ? Ink.faint : (active == metric ? metric.tint : Ink.text))
                        .lineLimit(1).minimumScaleFactor(0.82)
                    if metric == .power, let source = powerBasis.scope(row) {
                        Text(source).font(.system(size: 9)).foregroundStyle(Ink.muted)
                    }
                }
                .frame(width: widths.width(metric), alignment: .trailing)
                .help(valueHelp(metric))
            }
        }
        .padding(.horizontal, ProcessWidths.inset).frame(maxWidth: .infinity, alignment: .center).frame(height: 45)
        .background(hovered ? Color.white.opacity(0.045) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.047)).frame(height: 1).padding(.horizontal, ProcessWidths.inset) }
        .contentShape(Rectangle()).onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.name + ", " + kind)
        .accessibilityValue(ProcessColumn.allCases.dropFirst().map {
            let source = $0 == .power ? " " + (powerBasis.scope(row) ?? "") : ""
            return "\($0.rawValue)\(source) \($0.formatted(row, basis: powerBasis))"
        }.joined(separator: ", "))
    }

    private var kind: String {
        let category = row.isApp ? "App" : "Service"
        if row.processCount > 1 { return "\(category) · \(row.processCount) processes" }
        return row.pid.map { "\(category) · PID \($0)" } ?? category
    }

    private func valueHelp(_ column: ProcessColumn) -> String {
        guard column.value(row, basis: powerBasis) != nil else { return "Unavailable or awaiting comparable samples." }
        if column == .memory && row.memoryIncludesResident { return "Includes resident memory for processes with restricted footprint counters." }
        if column == .disk { return "Read \(speed(row.diskReadBps)) · Write \(speed(row.diskWriteBps))" }
        return column.definition
    }
}

@MainActor
private enum AppIcons {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    static func icon(_ path: String) -> NSImage {
        if let existing = cache.object(forKey: path as NSString) { return existing }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}
