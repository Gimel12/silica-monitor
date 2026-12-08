import Foundation
import Combine

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", processor = "Processor", graphics = "Graphics", neural = "Neural Engine"
    case memory = "Memory", storage = "Storage", power = "Power & thermals", processes = "Apps & Services"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .processor: return "cpu"
        case .graphics: return "square.3.layers.3d"
        case .neural: return "point.3.connected.trianglepath.dotted"
        case .memory: return "memorychip"
        case .storage: return "internaldrive"
        case .power: return "bolt"
        case .processes: return "list.bullet.rectangle"
        }
    }
}

struct Frame {
    let date: Date
    let run: Int
    let interval: Double
    let system: SystemSample
    let hardware: HardwareSample
    let battery: BatteryReading

    var computeWatts: Double? {
        guard let cpu = hardware.cpuWatts, let gpu = hardware.gpuWatts, let ane = hardware.aneWatts else { return nil }
        return cpu + gpu + ane
    }
    var memoryPercent: Double? {
        guard system.memoryTotal > 0 else { return nil }
        return 100 * Double(system.memoryUsed) / Double(system.memoryTotal)
    }
}

final class Monitor: ObservableObject {
    @Published var page: Page = .overview {
        didSet {
            guard page != oldValue else { return }
            if page == .processes || oldValue == .processes { configureProcessSampling() }
        }
    }
    @Published private(set) var processSnapshot: ProcessSnapshot?
    @Published private(set) var history = [Frame]()
    @Published private(set) var paused = false
    @Published private(set) var interval = [1.0, 2.0, 5.0].contains(UserDefaults.standard.double(forKey: "interval"))
        ? UserDefaults.standard.double(forKey: "interval") : 1.0
    @Published private(set) var processInterval = UserDefaults.standard.double(forKey: "processInterval") == 5 ? 5.0 : 3.0
    var displayedInterval: Double { page == .processes ? processInterval : interval }
    @Published var span = 60.0
    var latest: Frame? { history.last }

    private let queue = DispatchQueue(label: "net.nexgen.silica.telemetry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var run = 0
    private let processQueue = DispatchQueue(label: "net.nexgen.silica.processes", qos: .utility)
    private var processTimer: DispatchSourceTimer?
    private var processRun = 0

    private func configureProcessSampling() {
        processTimer?.cancel()
        processTimer = nil
        processRun += 1
        guard page == .processes else {
            processSnapshot = nil
            return
        }
        guard !paused else { return }
        let session = processRun
        let cadence = processInterval
        let timer = DispatchSource.makeTimerSource(queue: processQueue)
        var sampler: ProcessMetrics?
        timer.setEventHandler { [weak self] in
            if sampler == nil { sampler = ProcessMetrics() }
            guard let sampler else { return }
            let snapshot = autoreleasepool { sampler.sample() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.processRun == session, !self.paused else { return }
                self.processSnapshot = snapshot
            }
        }
        timer.schedule(deadline: .now(), repeating: cadence, leeway: .milliseconds(200))
        processTimer = timer
        timer.resume()
    }

    func start() {
        timer?.cancel()
        run += 1
        let session = run, seconds = interval
        let timer = DispatchSource.makeTimerSource(queue: queue)
        var system: SystemMetrics?
        var hardware: HardwareSensors?
        timer.setEventHandler { [weak self] in
            if system == nil { system = SystemMetrics() }
            if hardware == nil { hardware = HardwareSensors() }
            guard let system, let hardware else { return }
            let frame = autoreleasepool {
                Frame(date: Date(), run: session, interval: seconds, system: system.sample(),
                      hardware: hardware.sample(), battery: readBattery())
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.run == session, !self.paused else { return }
                if let previous = self.latest, frame.date < previous.date { self.history.removeAll() }
                let cutoff = frame.date.addingTimeInterval(-905)
                if let first = self.history.first, first.date < cutoff {
                    self.history.removeFirst(self.history.prefix { $0.date < cutoff }.count)
                }
                self.history.append(frame)
            }
        }
        timer.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(100))
        self.timer = timer
        timer.resume()
        configureProcessSampling()
    }

    func togglePause() {
        paused.toggle()
        if paused {
            timer?.cancel()
            timer = nil
            run += 1
            configureProcessSampling()
        } else { start() }
    }
    func setInterval(_ value: Double) {
        if page == .processes {
            guard value != processInterval else { return }
            processInterval = value
            UserDefaults.standard.set(value, forKey: "processInterval")
            if !paused { configureProcessSampling() }
            return
        }
        guard value != interval else { return }
        interval = value
        UserDefaults.standard.set(value, forKey: "interval")
        if !paused { start() }
    }
    deinit {
        timer?.cancel()
        processTimer?.cancel()
    }
}

func number(_ value: Double?, _ digits: Int = 0) -> String {
    guard let value, value.isFinite else { return "—" }
    return String(format: "%.\(digits)f", value)
}

func watts(_ value: Double?) -> String {
    guard let value else { return "—" }
    if value > 0 && value < 0.1 { return "\(number(value * 1000)) mW" }
    return "\(number(value, value < 10 ? 2 : 1)) W"
}

func bytes(_ amount: UInt64, memory: Bool = false) -> String {
    let base = memory ? 1024.0 : 1000.0
    let value = Double(amount)
    if value >= pow(base, 4) { return "\(number(value / pow(base, 4), 2)) TB" }
    if value >= pow(base, 3) { return "\(number(value / pow(base, 3), 1)) GB" }
    if value >= pow(base, 2) { return "\(number(value / pow(base, 2))) MB" }
    if value >= base { return "\(number(value / base)) KB" }
    return "\(amount) B"
}

func percent(_ value: Double?) -> String { value.map { "\(number($0))%" } ?? "—" }
func temperature(_ value: Double?) -> String { value.map { "\(number($0, 1)) °C" } ?? "—" }
func speed(_ value: Double?) -> String {
    guard let value, value >= 0, value.isFinite else { return "—" }
    return bytes(UInt64(value)) + "/s"
}
