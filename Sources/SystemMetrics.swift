import Darwin
import Foundation
import IOKit

struct CoreReading: Sendable {
    let index: Int
    let group: String
    let percent: Double?
}

struct VolumeReading: Sendable {
    let name: String
    let path: String
    let total: UInt64
    let available: UInt64
}

struct SystemSample: Sendable {
    let cpuPercent: Double?
    let cores: [CoreReading]
    let memoryUsed: UInt64
    let memoryTotal: UInt64
    let memoryCompressed: UInt64
    let memoryWired: UInt64
    let swapUsed: UInt64
    let pressure: String
    let volumes: [VolumeReading]
    let diskReadBps: Double?
    let diskWriteBps: Double?
    let chip: String
    let model: String
    let uptime: TimeInterval
    var isAppleSilicon: Bool { chip.hasPrefix("Apple ") }
    var memoryLabel: String { isAppleSilicon ? "Unified memory" : "Memory" }
}

// Call from one sampling queue. Each value comes from a local kernel or I/O registry counter.
final class SystemMetrics {
    private let host = mach_host_self()
    private let coreGroups = SystemMetrics.coreTopology()
    private let chip = SystemMetrics.sysctlString("machdep.cpu.brand_string") ?? "Unknown processor"
    private let model = SystemMetrics.modelName()
    private let memoryTotal = ProcessInfo.processInfo.physicalMemory
    private let pageSize = UInt64(getpagesize())
    private var previousTicks: [[UInt32]]?
    private var previousIO: [UInt64: DriveCounter] = [:]
    private var lastSample: TimeInterval?
    private var volumes: [VolumeReading] = []
    private var lastVolumeRead = -Double.infinity
    private let bootTime: TimeInterval? = {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return nil }
        return Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000
    }()

    deinit { mach_port_deallocate(mach_task_self_, host) }

    func sample() -> SystemSample {
        let now = Date().timeIntervalSince1970
        let elapsed = lastSample.map { now - $0 }
        lastSample = now
        // Reseed interval-based measurements after sleep, clock changes, or a long pause.
        if let elapsed, elapsed <= 0 || elapsed > 60 {
            previousTicks = nil
            previousIO = [:]
        }
        let cpu = sampleCPU()
        let memory = sampleMemory()
        let disk = sampleDriveIO(elapsed: elapsed)
        if now - lastVolumeRead >= 5 || now < lastVolumeRead {
            volumes = mountedVolumes()
            lastVolumeRead = now
        }
        return SystemSample(
            cpuPercent: cpu.total, cores: cpu.cores,
            memoryUsed: memory.used, memoryTotal: memory.valid ? memoryTotal : 0,
            memoryCompressed: memory.compressed, memoryWired: memory.wired,
            swapUsed: Self.swapUsed(), pressure: Self.memoryPressure(),
            volumes: volumes, diskReadBps: disk.read, diskWriteBps: disk.write,
            chip: chip, model: model, uptime: bootTime.map { max(0, now - $0) } ?? ProcessInfo.processInfo.systemUptime
        )
    }

    private func sampleCPU() -> (total: Double?, cores: [CoreReading]) {
        var processorCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processorCount, &info, &count) == KERN_SUCCESS,
              let info else {
            previousTicks = nil
            return (nil, [])
        }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let stateCount = Int(CPU_STATE_MAX)
        guard Int(count) >= Int(processorCount) * stateCount else {
            previousTicks = nil
            return (nil, [])
        }
        var samples: [[UInt32]] = []
        var cores: [CoreReading] = []
        var totalBusy: UInt64 = 0
        var totalTicks: UInt64 = 0
        for core in 0..<Int(processorCount) {
            let ticks = (0..<stateCount).map { UInt32(bitPattern: info[core * stateCount + $0]) }
            samples.append(ticks)
            var usage: Double?
            if let previous = previousTicks, previous.count == Int(processorCount) {
                let delta = (0..<stateCount).map { UInt64(ticks[$0] &- previous[core][$0]) }
                let total = delta.reduce(0, +)
                let busy = total - delta[Int(CPU_STATE_IDLE)]
                if total > 0 {
                    usage = Double(busy) * 100 / Double(total)
                    totalTicks += total
                    totalBusy += busy
                }
            }
            cores.append(CoreReading(index: core, group: coreGroups[core] ?? "CPU", percent: usage))
        }
        previousTicks = samples
        return (totalTicks > 0 ? Double(totalBusy) * 100 / Double(totalTicks) : nil, cores)
    }

    private func sampleMemory() -> (valid: Bool, used: UInt64, compressed: UInt64, wired: UInt64) {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return (false, 0, 0, 0) }
        let anonymous = UInt64(vm.internal_page_count)
        let appPages = anonymous - min(anonymous, UInt64(vm.purgeable_count))
        let compressed = UInt64(vm.compressor_page_count) * pageSize
        let wired = UInt64(vm.wire_count) * pageSize
        let used = min(memoryTotal, appPages * pageSize + compressed + wired)
        return (true, used, compressed, wired)
    }

    private static func swapUsed() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? swap.xsu_used : 0
    }

    private static func memoryPressure() -> String {
        switch sysctlInt("kern.memorystatus_vm_pressure_level") {
        case 1: return "Normal"
        case 2: return "Warning"
        case 4: return "Critical"
        default: return "Unavailable"
        }
    }

    private struct DriveCounter {
        let read: UInt64
        let write: UInt64
    }

    private func sampleDriveIO(elapsed: TimeInterval?) -> (read: Double?, write: Double?) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            previousIO.removeAll()
            return (nil, nil)
        }
        defer { IOObjectRelease(iterator) }
        var current: [UInt64: DriveCounter] = [:]
        var read: UInt64 = 0
        var write: UInt64 = 0
        var matched = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let stats = Self.property(service, "Statistics") as? [String: Any],
                  let readBytes = stats["Bytes (Read)"] as? NSNumber,
                  let writeBytes = stats["Bytes (Write)"] as? NSNumber else { continue }
            let counter = DriveCounter(read: readBytes.uint64Value, write: writeBytes.uint64Value)
            current[id] = counter
            // Compare matching devices so plugging in a volume cannot create a spike.
            if let old = previousIO[id], counter.read >= old.read, counter.write >= old.write {
                read += counter.read - old.read
                write += counter.write - old.write
                matched = true
            }
        }
        previousIO = current
        guard matched, let elapsed, elapsed > 0 else { return (nil, nil) }
        return (Double(read) / elapsed, Double(write) / elapsed)
    }

    private func mountedVolumes() -> [VolumeReading] {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return [] }
        defer { free(mounts) }
        var found: [VolumeReading] = []
        for index in 0..<Int(count) {
            var mount = mounts[index]
            let path = Self.cString(from: &mount.f_mntonname)
            let source = Self.cString(from: &mount.f_mntfromname)
            guard mount.f_flags & UInt32(MNT_LOCAL) != 0,
                  mount.f_flags & UInt32(MNT_DONTBROWSE) == 0,
                  source.hasPrefix("/dev/") else { continue }
            // APFS exposes the shared container's free space here, including sibling volume usage.
            var stats = statfs()
            guard statfs(path, &stats) == 0, stats.f_blocks > 0 else { continue }
            let total = stats.f_blocks * UInt64(stats.f_bsize)
            let available = min(total, stats.f_bavail * UInt64(stats.f_bsize))
            let url = URL(fileURLWithPath: path)
            let name = path == "/" ? ((try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Startup disk") : url.lastPathComponent
            found.append(VolumeReading(name: name, path: path, total: total, available: available))
        }
        return found.sorted { lhs, rhs in
            if (lhs.path == "/") != (rhs.path == "/") { return lhs.path == "/" }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func cString<T>(from tuple: inout T) -> String {
        withUnsafeBytes(of: &tuple) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    private static func sysctlInt(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func registryString(_ entry: io_registry_entry_t, _ key: String) -> String? {
        let value = property(entry, key)
        if let data = value as? Data {
            return String(decoding: data.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return value as? String
    }

    private static func modelName() -> String {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if product != 0 {
            defer { IOObjectRelease(product) }
            if let name = registryString(product, "product-name") { return name.components(separatedBy: " (").first ?? name }
        }
        return sysctlString("hw.model") ?? "Mac"
    }

    private static func coreTopology() -> [Int: String] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return [:] }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var typesByID: [Int: String] = [:]
        while case let cpu = IOIteratorNext(iterator), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            if let id = property(cpu, "logical-cpu-id") as? NSNumber, let type = registryString(cpu, "cluster-type") {
                typesByID[id.intValue] = type
            }
        }
        // Apple ranks perflevel0 highest. M5 Pro's P and M clusters are named Super and
        // Performance; older P/E chips have Performance and Efficiency clusters.
        let rank = ["S": 0, "P": 1, "M": 2, "E": 3]
        let counts = typesByID.values.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let types = counts.keys.sorted { (rank[$0] ?? 99) < (rank[$1] ?? 99) }
        var names: [String: String] = [:]
        if Int(sysctlInt("hw.nperflevels") ?? 0) == types.count, types.allSatisfy({ rank[$0] != nil }) {
            for (level, type) in types.enumerated() {
                if Int(sysctlInt("hw.perflevel\(level).logicalcpu") ?? 0) == counts[type] {
                    names[type] = sysctlString("hw.perflevel\(level).name")
                }
            }
        }
        return typesByID.mapValues { names[$0] ?? "\($0) cluster" }
    }
}
