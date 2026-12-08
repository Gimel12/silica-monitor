import Darwin
import Foundation

struct ProcessReading: Identifiable, Sendable {
    let id: String
    let name: String
    let bundlePath: String?
    let pid: Int32?
    let isApp: Bool
    let processCount: Int
    let cpuPercent: Double?
    let memoryBytes: UInt64?
    let memoryIncludesResident: Bool
    let cpuWatts: Double?
    let computeWatts: Double?
    let gpuMillisecondsPerSecond: Double?
    let diskReadBps: Double?
    let diskWriteBps: Double?
}

struct ProcessSnapshot: Sendable {
    let date: Date
    let rows: [ProcessReading]
    let processCount: Int
    let energyAccessibleCount: Int
}

// One instance per serial sampling session. A process needs a pair of live
// observations for rate measurements; its birth timestamp prevents PID reuse.
final class ProcessMetrics {
    private struct Identity {
        let startedMicros: UInt64
        let shortName: String
        let name: String
        let bundlePath: String?
        let mainExecutable: Bool
    }
    private struct Counters {
        let startedMicros: UInt64
        let hasUsage: Bool
        let cpuSeconds: Double?
        let energy: UInt64?
        let reads: UInt64?
        let writes: UInt64?
    }
    private struct ResidentSample {
        let cpuSeconds: Double
        let rssBytes: UInt64?
    }
    private struct Group {
        let name: String
        let bundlePath: String?
        let pid: Int32?
        var count = 0
        var cpu: Double? = 0
        var memory: UInt64? = 0
        var energy: Double? = 0
        var reads: Double? = 0
        var writes: Double? = 0
        var gpu: Double?
        var includesResident = false

        // Publish complete totals for footprint, CPU, CPU energy and I/O. GPU
        // attribution is specifically the sum of the command queues reported.
        mutating func add(cpu: Double?, memory: UInt64?, energy: Double?,
                          reads: Double?, writes: Double?, gpu: Double?, resident: Bool) {
            count += 1
            self.cpu = Self.addBoth(self.cpu, cpu)
            self.memory = Self.addBoth(self.memory, memory)
            self.energy = Self.addBoth(self.energy, energy)
            self.reads = Self.addBoth(self.reads, reads)
            self.writes = Self.addBoth(self.writes, writes)
            if let gpu { self.gpu = (self.gpu ?? 0) + gpu }
            if resident && memory != nil { includesResident = true }
        }
        private static func addBoth<T: AdditiveArithmetic>(_ lhs: T?, _ rhs: T?) -> T? {
            guard let lhs, let rhs else { return nil }
            return lhs + rhs
        }
    }

    private let gpuMeter = GPUProcessMetrics()
    private let coalitionMeter = CoalitionPowerMeter()
    private var identities: [Int32: Identity] = [:]
    private var previous: [Int32: Counters] = [:]
    private var previousTime: UInt64?
    private var previousDate: Date?
    private var bundleNames: [String: String] = [:]
    private let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) * 1e-9
    }()

    func sample() -> ProcessSnapshot {
        let date = Date()
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let elapsed = previousTime.flatMap { before -> Double? in
            guard now > before else { return nil }
            let interval = Double(now - before) * 1e-9
            return interval > 0.05 && interval <= 30 ? interval : nil
        }
        let lastDate = previousDate
        previousTime = now
        previousDate = date

        var pointer: UnsafeMutablePointer<SilicaTaskRecord>?
        let count = SilicaCopyTasks(&pointer)
        defer { free(pointer) }
        let records = UnsafeBufferPointer(start: pointer, count: count)
        let gpu = gpuMeter.sample()
        let protectedPIDs = records.lazy.filter { !$0.hasUsage }.map { String($0.pid) }
        let fallback = protectedPIDs.isEmpty ? [:] : Self.readProtectedTasks(pidList: protectedPIDs.joined(separator: ","))
        var currentIdentities: [Int32: Identity] = [:]
        currentIdentities.reserveCapacity(count)
        for record in records {
            let shortName = withUnsafeBytes(of: record.shortName) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            if let cached = identities[record.pid], cached.startedMicros == record.startedMicros, cached.shortName == shortName {
                currentIdentities[record.pid] = cached
            } else {
                currentIdentities[record.pid] = Self.identify(record, shortName: shortName)
            }
        }
        identities = currentIdentities

        var next: [Int32: Counters] = [:]
        var groups: [String: Group] = [:]
        var owners: [Int32: String] = [:]
        var energyReadable = 0
        next.reserveCapacity(count)
        for record in records {
            guard let identity = identities[record.pid] else { continue }
            let responsible = identities[SilicaResponsiblePID(record.pid)]
            // The kernel can retain a responsibility PID after its original owner exits.
            let ownerBundle = responsible.flatMap { $0.startedMicros <= record.startedMicros ? $0.bundlePath : nil }
            let app = identity.mainExecutable ? identity.bundlePath : ownerBundle ?? identity.bundlePath
            let groupID = app.map { "app:" + $0 } ?? "task:\(record.pid):\(record.startedMicros)"
            owners[record.pid] = groupID
            if groups[groupID] == nil {
                groups[groupID] = Group(name: app.map { nameForBundle($0) } ?? identity.name,
                                        bundlePath: app, pid: app == nil ? record.pid : nil)
            }

            let protected = record.hasUsage ? nil : fallback[record.pid]
            let energy: UInt64? = record.hasUsage && record.energyNanojoules > 0 ? record.energyNanojoules : nil
            if energy != nil { energyReadable += 1 }
            let counter = Counters(startedMicros: record.startedMicros, hasUsage: record.hasUsage,
                                   cpuSeconds: record.hasUsage ? Double(record.cpuTicks) * secondsPerTick : protected?.cpuSeconds,
                                   energy: energy, reads: record.hasUsage ? record.diskReadBytes : nil,
                                   writes: record.hasUsage ? record.diskWriteBytes : nil)
            next[record.pid] = counter
            var prior = previous[record.pid]
            if prior?.startedMicros != counter.startedMicros || prior?.hasUsage != counter.hasUsage { prior = nil }

            // A process born inside a known interval began with zero cumulative
            // work. This keeps newly created helpers in their application's total.
            let born = Double(record.startedMicros) * 1e-6
            if prior == nil, let lastDate, elapsed != nil,
               born >= lastDate.timeIntervalSince1970, born <= date.timeIntervalSince1970 {
                prior = Counters(startedMicros: counter.startedMicros, hasUsage: counter.hasUsage,
                                 cpuSeconds: 0, energy: 0, reads: 0, writes: 0)
            }
            var cpu: Double?
            if let elapsed, let before = prior?.cpuSeconds, let after = counter.cpuSeconds, after >= before {
                cpu = (after - before) / elapsed * 100
            }
            func rate(_ current: UInt64?, _ old: UInt64?) -> Double? {
                guard let elapsed, let current, let old, current >= old else { return nil }
                return Double(current - old) / elapsed
            }
            groups[groupID]?.add(cpu: cpu,
                                 memory: record.hasUsage ? record.footprintBytes : protected?.rssBytes,
                                 energy: rate(counter.energy, prior?.energy).map { $0 * 1e-9 },
                                 reads: rate(counter.reads, prior?.reads), writes: rate(counter.writes, prior?.writes),
                                 gpu: gpu[record.pid], resident: !record.hasUsage)
        }
        previous = next
        let computePower = coalitionMeter.sample(owners: owners)
        let rows = groups.map { key, group in
            ProcessReading(id: key, name: group.name, bundlePath: group.bundlePath, pid: group.pid,
                           isApp: group.bundlePath != nil, processCount: group.count,
                           cpuPercent: group.cpu, memoryBytes: group.memory,
                           memoryIncludesResident: group.includesResident, cpuWatts: group.energy, computeWatts: computePower[key],
                           gpuMillisecondsPerSecond: group.gpu, diskReadBps: group.reads, diskWriteBps: group.writes)
        }
        return ProcessSnapshot(date: date, rows: rows, processCount: count, energyAccessibleCount: energyReadable)
    }

    private static func identify(_ record: SilicaTaskRecord, shortName: String) -> Identity {
        var buffer = [CChar](repeating: 0, count: 4096)
        let readable = SilicaExecutablePath(record.pid, &buffer, UInt32(buffer.count))
        let path = readable ? String(cString: buffer) : ""
        let name = path.isEmpty ? shortName : (path as NSString).lastPathComponent
        var bundlePath: String?
        var mainExecutable = false
        if let boundary = path.range(of: ".app/Contents/", options: .caseInsensitive) {
            let area = path[boundary.upperBound...]
            // Toolchains inside Xcode/Contents/Developer can execute independently.
            if !area.hasPrefix("Developer/") {
                bundlePath = String(path[..<boundary.lowerBound]) + String(path[boundary.lowerBound...].prefix(4))
                mainExecutable = area.hasPrefix("MacOS/") && area.dropFirst(6).allSatisfy { $0 != "/" }
            }
        }
        return Identity(startedMicros: record.startedMicros, shortName: shortName,
                        name: name.isEmpty ? "Process \(record.pid)" : name, bundlePath: bundlePath,
                        mainExecutable: mainExecutable)
    }

    private func nameForBundle(_ path: String) -> String {
        if let name = bundleNames[path] { return name }
        let url = URL(fileURLWithPath: path)
        let bundle = Bundle(url: url)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        bundleNames[path] = name
        return name
    }

    // Apple's ps can read CPU time and RSS for daemons whose task accounting
    // is restricted. Request only three numeric fields. No command lines,
    // environment, arguments, or user names are read.
    private static func readProtectedTasks(pidList: String) -> [Int32: ResidentSample] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", pidList, "-o", "pid=,time=,rss="]
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [:] }
        var result: [Int32: ResidentSample] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 3, let pid = Int32(fields[0]), let rss = UInt64(fields[2]),
                  let seconds = parseCPUTime(fields[1]) else { continue }
            result[pid] = ResidentSample(cpuSeconds: seconds, rssBytes: rss > 0 ? rss * 1024 : nil)
        }
        return result
    }

    private static func parseCPUTime(_ text: Substring) -> Double? {
        // ps uses minutes:seconds.hundredths; handle day/hour-prefixed forms as well.
        let parts = text.split(separator: "-", maxSplits: 1)
        guard let clock = parts.last, !clock.isEmpty else { return nil }
        let fields = clock.split(separator: ":")
        guard !fields.isEmpty && fields.count <= 3 else { return nil }
        var total = 0.0
        for field in fields {
            guard let amount = Double(field), amount >= 0 else { return nil }
            total = total * 60 + amount
        }
        if parts.count == 2 {
            guard let days = Double(parts[0]) else { return nil }
            total += days * 86400
        }
        return total
    }
}
