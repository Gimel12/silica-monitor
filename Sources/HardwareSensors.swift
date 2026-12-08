import Darwin
import Foundation

struct HardwareSample: Sendable {
    var cpuWatts: Double?
    var gpuWatts: Double?
    var aneWatts: Double?
    var systemWatts: Double?
    var gpuPercent: Double?
    var cpuCelsius: Double?
    var gpuCelsius: Double?
    var anePercent: Double?
}

// Use only on the serial sampling queue. Component power is energy divided by
// elapsed time over a short window, so irregular firmware counter updates
// cannot flicker between idle and double the true draw on consecutive frames.
final class HardwareSensors {
    private struct EnergyReading {
        let time: TimeInterval
        let cpu: Double
        let gpu: Double
        let ane: Double
    }

    private var reader: OpaquePointer?
    private var recent: [EnergyReading] = []

    deinit { SilicaCloseSensors(reader) }

    func sample() -> HardwareSample {
        let now = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        if let last = recent.last, now - last.time > 30 {
            // Reconnect after sleep and start a fresh power interval.
            SilicaCloseSensors(reader)
            reader = nil
            recent.removeAll(keepingCapacity: true)
        }
        if reader == nil { reader = SilicaOpenSensors() }

        let raw = SilicaReadSensors(reader)
        let current = EnergyReading(time: now, cpu: raw.cpuJoules, gpu: raw.gpuJoules, ane: raw.aneJoules)
        if let last = recent.last, current.cpu < last.cpu || current.gpu < last.gpu || current.ane < last.ane {
            recent.removeAll(keepingCapacity: true)
        }
        recent.append(current)
        while recent.count > 2 && now - recent[1].time >= 4 {
            recent.removeFirst()
        }

        func watts(_ energy: KeyPath<EnergyReading, Double>) -> Double? {
            guard let first = recent.first, now - first.time > 0.25 else { return nil }
            let result = (current[keyPath: energy] - first[keyPath: energy]) / (now - first.time)
            return result.isFinite && result >= 0 ? result : nil
        }

        return HardwareSample(
            cpuWatts: watts(\.cpu), gpuWatts: watts(\.gpu), aneWatts: watts(\.ane),
            systemWatts: raw.systemWatts.isFinite ? raw.systemWatts : nil,
            gpuPercent: raw.gpuPercent.isFinite ? raw.gpuPercent : nil,
            cpuCelsius: raw.cpuCelsius.isFinite ? raw.cpuCelsius : nil,
            gpuCelsius: raw.gpuCelsius.isFinite ? raw.gpuCelsius : nil,
            anePercent: nil
        )
    }
}
