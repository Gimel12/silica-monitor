import Foundation

/// Direct compute-energy attribution for complete, exclusive resource coalitions.
/// A process row may own several coalitions. A coalition may also be shared by several rows.
final class CoalitionPowerMeter {
    private struct Reading {
        let owner: String
        let counters: SilicaCoalitionCounters
    }

    private var previous: [UInt64: Reading] = [:]
    private var lastSample: UInt64?
    private var seenCPU = false
    private var seenGPU = false
    private var seenANE = false

    /// Returns CPU + GPU + Neural Engine watts only for a complete group of stable coalitions.
    func sample(owners: [Int32: String]) -> [String: Double] {
        #if !arch(arm64)
        return [:]
        #else
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        var memberships: [UInt64: [String: Int]] = [:]
        var incomplete = Set<String>()
        for (pid, owner) in owners {
            let id = SilicaResourceCoalition(pid)
            if id == 0 { incomplete.insert(owner) }
            else { memberships[id, default: [:]][owner, default: 0] += 1 }
        }

        var current: [UInt64: Reading] = [:]
        var rates: [String: Double] = [:]
        let elapsed = lastSample.flatMap { now > $0 && now - $0 <= 30_000_000_000 ? Double(now - $0) : nil }
        for (id, membership) in memberships {
            var counters = SilicaCoalitionCounters()
            guard SilicaCoalitionEnergy(id, &counters) else {
                incomplete.formUnion(membership.keys)
                continue
            }
            seenCPU = seenCPU || counters.cpuNanojoules > 0
            seenGPU = seenGPU || counters.gpuNanojoules > 0
            seenANE = seenANE || counters.aneNanojoules > 0
            guard membership.count == 1, let (owner, count) = membership.first,
                  UInt64(count) == counters.started - counters.exited else {
                incomplete.formUnion(membership.keys)
                continue
            }
            current[id] = Reading(owner: owner, counters: counters)
            guard let elapsed, let old = previous[id], old.owner == owner,
                  counters.started == old.counters.started, counters.exited == old.counters.exited,
                  counters.cpuNanojoules >= old.counters.cpuNanojoules,
                  counters.gpuNanojoules >= old.counters.gpuNanojoules,
                  counters.aneNanojoules >= old.counters.aneNanojoules else {
                incomplete.insert(owner)
                continue
            }
            let cpu = Double(counters.cpuNanojoules - old.counters.cpuNanojoules)
            let gpu = Double(counters.gpuNanojoules - old.counters.gpuNanojoules)
            let ane = Double(counters.aneNanojoules - old.counters.aneNanojoules)
            rates[owner, default: 0] += (cpu + gpu + ane) / elapsed
        }
        // If an owner lost an entire coalition mid-interval, its remaining coalitions only
        // cover part of the interval's work. Wait for a stable, complete sample.
        for (id, old) in previous where current[id]?.owner != old.owner {
            incomplete.insert(old.owner)
        }
        previous = current
        lastSample = now
        guard seenCPU && seenGPU && seenANE else { return [:] }
        return rates.filter { !incomplete.contains($0.key) }
        #endif
    }
}
