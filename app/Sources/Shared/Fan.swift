// GameBridge — fan control: what can be asked for and how the speed is decided.
// Shared by the app and its fan service; nothing here touches the hardware.

import Foundation

/// The installed service and the app must agree on this; raised only when the service has
/// to be replaced, since that asks for the password again.
let fanServiceVersion = 1
let fanServiceName = "com.jgptrd.gamebridge.fan"
let fanServicePath = "/Library/PrivilegedHelperTools/" + fanServiceName
let fanSocketPath = "/var/run/" + fanServiceName + ".sock"

/// What the user wants: one line of text from the app to the service.
enum FanRequest: Equatable {
    case auto
    /// Fixed speed, in RPM of the first fan.
    case speed(Double)
    /// Keep the hottest of CPU and GPU around this many °C.
    case temperature(Double)
    case full

    static let temperatures = 55.0...90.0

    var text: String {
        switch self {
        case .auto: return "auto"
        case .speed(let v): return "speed \(Int(v))"
        case .temperature(let v): return "temperature \(Int(v))"
        case .full: return "full"
        }
    }

    /// Anything unexpected means auto.
    init(text: String) {
        let p = text.split(whereSeparator: \.isWhitespace)
        let value = p.count == 2 ? Double(p[1]).flatMap { $0.isFinite ? $0 : nil } : nil
        switch (p.first, value) {
        case ("speed", let v?): self = .speed(v)
        case ("temperature", let v?): self = .temperature(min(max(v, Self.temperatures.lowerBound), Self.temperatures.upperBound))
        case ("full", _) where p.count == 1: self = .full
        default: self = .auto
        }
    }
}

/// What the service is doing, for the app to show.
struct FanStatus: Equatable {
    enum State: String {
        case auto, holding
        /// Faster than the chosen speed, because the Mac got too hot.
        case protecting
        /// Another app keeps changing the fan.
        case conflict
        /// The fan or the temperatures do not answer.
        case failed
        /// Another copy of GameBridge is using the service.
        case busy
    }
    var state: State
    /// 0 is the slowest speed the hardware allows and 1 the fastest.
    var level: Double

    var text: String { "\(state.rawValue) \(String(format: "%.3f", level))" }

    init(state: State, level: Double) { self.state = state; self.level = level }
    init?(text: String) {
        let p = text.split(whereSeparator: \.isWhitespace)
        guard p.count == 2, let s = State(rawValue: String(p[0])), let l = Double(p[1]) else { return nil }
        state = s; level = l
    }
}

/// Follows a temperature: faster the further above it, and learning the steady speed
/// that holds it. Speeds up quickly and slows down gently, so it is not heard hunting.
struct Thermostat {
    private(set) var level = 0.0
    private var steady = 0.0
    private var smooth: Double?

    mutating func step(_ temperature: Double, target: Double, seconds: Double) -> Double {
        let dt = min(max(seconds, 0), 5)
        let t = smooth.map { $0 + (temperature - $0) * min(1, 0.12 * dt) } ?? temperature
        smooth = t
        let error = t - target
        steady = min(1, max(0, steady + error * dt / 700))
        let wanted = min(1, max(0, steady + error / 28))
        level += min(0.10 * dt, max(-0.03 * dt, wanted - level))
        return level
    }
}

/// Turns the request and the temperature into a speed; nil leaves the fan to macOS.
struct FanLogic {
    /// With a fixed speed macOS no longer reacts to heat, so from here this does.
    static let limit = 95.0
    static let emergency = 102.0

    private var following = Thermostat()
    private var protection = Thermostat()
    private var previous = FanRequest.auto

    mutating func step(_ request: FanRequest, temperature: Double, range: ClosedRange<Double>, seconds: Double) -> FanStatus {
        if case .temperature = request, case .temperature = previous {} else { following = Thermostat() }
        if request == .auto { protection = Thermostat() }
        previous = request
        if request == .auto { return FanStatus(state: .auto, level: 0) }

        let safe = temperature >= Self.emergency ? 1 : protection.step(temperature, target: Self.limit, seconds: seconds)
        let chosen: Double
        switch request {
        case .auto, .full: chosen = 1
        case .speed(let rpm): chosen = min(1, max(0, (rpm - range.lowerBound) / (range.upperBound - range.lowerBound)))
        case .temperature(let t): chosen = following.step(temperature, target: t, seconds: seconds)
        }
        return FanStatus(state: safe > chosen + 0.01 ? .protecting : .holding, level: max(safe, chosen))
    }
}

/// The fan answers late: right after a write it still reports the old mode. So a switch
/// counts only once it is read back several times in a row, writing again if needed.
struct FanSwitch {
    let write: (Bool) -> Bool
    let read: () -> Bool
    var wait: (Double) -> Void = { usleep(UInt32($0 * 1_000_000)) }

    func turn(_ on: Bool, within seconds: Double) -> Bool {
        var steady = 0
        for i in 0..<Int(seconds / 0.05) {
            if i % 10 == 0 { _ = write(on) }
            wait(0.05)
            steady = read() == on ? steady + 1 : 0
            // Letting go is confirmed for longer: a late "on" must not win after we leave.
            if steady >= (on ? 3 : 10) { return true }
        }
        return false
    }
}

/// The fan as the service sees it; tests use a simulated one.
protocol FanHardware {
    var fans: [ClosedRange<Double>] { get }
    var temperature: Double? { get }
    func isManual(_ fan: Int) -> Bool
    func target(_ fan: Int) -> Double?
    func take(_ fan: Int) -> Bool
    func set(_ fan: Int, _ rpm: Double) -> Bool
    /// Back to macOS, every fan.
    func release()
}

/// One step per second: reads the request, moves the fan and notices when it is not ours.
final class FanKeeper {
    private let hardware: FanHardware
    private let fans: [ClosedRange<Double>]
    private var logic = FanLogic()
    private var holding = false
    private var written: [Double] = []
    /// The speeds before those: the fan may still be reporting them.
    private var before: [Double] = []
    private var blind = 0
    private var lost: [Double] = []
    /// After a problem the fan stays with macOS until something else is asked for.
    private var stopped: (request: FanRequest, state: FanStatus.State)?

    init(_ hardware: FanHardware) { self.hardware = hardware; fans = hardware.fans }

    func step(_ request: FanRequest, now: Double, seconds: Double) -> FanStatus {
        if let s = stopped {
            if s.request == request {
                // "Failed" promises that macOS has the fan, so make sure it does.
                if s.state == .failed, fans.indices.contains(where: hardware.isManual) { hardware.release() }
                return FanStatus(state: s.state, level: 0)
            }
            stopped = nil; lost = []; blind = 0
        }
        guard request != .auto else { release(); return logic.step(.auto, temperature: 0, range: 0...1, seconds: seconds) }
        guard let first = fans.first else { return stop(request, .failed) }
        guard let heat = hardware.temperature else {
            // Blind for a moment: as it is. For longer: macOS knows better.
            blind += 1
            return blind > 4 ? stop(request, .failed) : FanStatus(state: .holding, level: written.first.map { level($0, first) } ?? 0)
        }
        blind = 0
        let status = logic.step(request, temperature: heat, range: first, seconds: seconds)
        for (i, range) in fans.enumerated() {
            let rpm = (range.lowerBound + status.level * (range.upperBound - range.lowerBound)).rounded()
            let mine = holding && hardware.isManual(i)
            let moved = mine && hardware.target(i).map { min(abs($0 - written[i]), abs($0 - before[i])) > 40 } == true
            if holding, !mine || moved {
                // Waking from sleep takes it away once; another app, again and again.
                lost = lost.filter { now - $0 < 60 } + [now]
                if lost.count > 5 { return stop(request, .conflict) }
            }
            if !mine, !hardware.take(i) { return stop(request, .failed) }
            guard hardware.set(i, rpm) else { return stop(request, .failed) }
            if written.count <= i { written.append(rpm); before.append(rpm) } else { before[i] = written[i]; written[i] = rpm }
        }
        holding = true
        return status
    }

    func release() {
        if holding || !written.isEmpty { hardware.release() }
        holding = false; written = []; before = []
    }

    private func level(_ rpm: Double, _ r: ClosedRange<Double>) -> Double { (rpm - r.lowerBound) / (r.upperBound - r.lowerBound) }

    private func stop(_ request: FanRequest, _ state: FanStatus.State) -> FanStatus {
        // Not after a conflict: the other app has the fan and macOS would not get it.
        if state == .conflict { holding = false; written = []; before = [] } else { hardware.release(); holding = false; written = []; before = [] }
        stopped = (request, state)
        return FanStatus(state: state, level: 0)
    }
}
