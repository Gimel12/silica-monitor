import Foundation
import IOKit

/// Samples accumulated execution time on GPU command queues exposed by the driver.
/// Call from the process sampler's serial queue. Multiple queues can execute concurrently.
final class GPUProcessMetrics {
    private struct Client {
        let pid: Int32
        let queues: Int
        let nanoseconds: UInt64
    }

    private var previous: [UInt64: Client] = [:]
    private var lastSample: UInt64?

    /// Reported milliseconds of GPU work per second for each readable PID.
    func sample() -> [Int32: Double] {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        guard let clients = readClients() else {
            previous.removeAll()
            lastSample = nil
            return [:]
        }
        defer {
            previous = clients
            lastSample = now
        }
        guard let lastSample, now > lastSample, now - lastSample <= 30_000_000_000 else { return [:] }
        let elapsed = Double(now - lastSample)
        var rates: [Int32: Double] = [:]
        for (id, client) in clients {
            // A new client, a changed queue set, or a reset needs a fresh baseline.
            guard let old = previous[id], old.pid == client.pid, old.queues == client.queues,
                  client.nanoseconds >= old.nanoseconds else { continue }
            let delta = client.nanoseconds - old.nanoseconds
            rates[client.pid, default: 0] += Double(delta) * 1000 / elapsed
        }
        return rates
    }

    private func readClients() -> [UInt64: Client]? {
        var devices: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &devices) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(devices) }

        var clients: [UInt64: Client] = [:]
        while case let device = IOIteratorNext(devices), device != 0 {
            defer { IOObjectRelease(device) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &children) == KERN_SUCCESS else { return nil }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                // Apple GPU clients live below the accelerator as unregistered services.
                guard let usage = property(child, "AppUsage") as? [[String: Any]],
                      let owner = property(child, "IOUserClientCreator") as? String,
                      owner.hasPrefix("pid "),
                      let pid = Int32(owner.dropFirst(4).prefix(while: { $0.isASCII && $0.isNumber })), pid > 0 else { continue }
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS else { continue }
                var total: UInt64 = 0
                var valid = true
                for queue in usage {
                    guard let counter = queue["accumulatedGPUTime"] as? NSNumber, counter.int64Value >= 0 else {
                        valid = false
                        break
                    }
                    let addition = total.addingReportingOverflow(counter.uint64Value)
                    if addition.overflow {
                        valid = false
                        break
                    }
                    total = addition.partialValue
                }
                if valid {
                    clients[id] = Client(pid: pid, queues: usage.count, nanoseconds: total)
                }
            }
            guard IOIteratorIsValid(children) != 0 else { return nil }
        }
        return IOIteratorIsValid(devices) != 0 ? clients : nil
    }

    private func property(_ entry: io_registry_entry_t, _ name: String) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
