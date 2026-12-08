import Foundation
import IOKit
import IOKit.ps

struct BatteryReading {
    let percent: Double?
    let source: String
    /// Net electrical power at the battery. Positive means charging and negative means discharging.
    let flowWatts: Double?
    let isCharging: Bool
}

func readBattery() -> BatteryReading {
    let powerInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
    let provider = powerInfo.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
    let sourceName: String
    switch provider {
    case kIOPMACPowerKey: sourceName = "AC power"
    case kIOPMBatteryPowerKey: sourceName = "Battery"
    case kIOPMUPSPowerKey: sourceName = "UPS"
    default: sourceName = "Unknown"
    }

    let missing = BatteryReading(percent: nil, source: sourceName, flowWatts: nil, isCharging: false)
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != IO_OBJECT_NULL else { return missing }
    defer { IOObjectRelease(service) }

    var raw: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
          let properties = raw?.takeRetainedValue() as? [String: Any],
          properties["BatteryInstalled"] as? Bool != false else { return missing }

    var percent: Double?
    if let capacity = properties["CurrentCapacity"] as? NSNumber,
       let maximum = properties["MaxCapacity"] as? NSNumber,
       maximum.doubleValue > 0, (0...maximum.doubleValue).contains(capacity.doubleValue) {
        percent = 100 * capacity.doubleValue / maximum.doubleValue
    }

    var flow: Double?
    if let voltage = properties["Voltage"] as? NSNumber,
       let current = (properties["InstantAmperage"] ?? properties["Amperage"]) as? NSNumber {
        // Some battery controllers publish a negative mA reading as an unsigned 32-bit number.
        let value = current.int64Value
        let signed = (Int64(Int32.max) + 1 ... Int64(UInt32.max)).contains(value)
            ? Int64(Int32(bitPattern: UInt32(value))) : value
        if (1_000...40_000).contains(voltage.int64Value), (-40_000...40_000).contains(signed) {
            flow = Double(signed) * voltage.doubleValue / 1_000_000
        }
    }

    let external = properties["ExternalConnected"] as? Bool
    let source = sourceName == "Unknown"
        ? external.map { $0 ? "AC power" : "Battery" } ?? sourceName
        : sourceName
    return BatteryReading(percent: percent, source: source, flowWatts: flow,
                          isCharging: properties["IsCharging"] as? Bool ?? false)
}
