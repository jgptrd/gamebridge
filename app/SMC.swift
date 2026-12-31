// GameBridge — access to the Mac's sensors and fan, shared by the app and its fan helper.

import Foundation
import IOKit

/// The Mac's own sensors: temperatures, fan and power. Reading needs no permission;
/// macOS only lets an administrator's process write, which just the fan helper does.
final class SMC {
    private struct Version { var a: UInt8 = 0, b: UInt8 = 0, c: UInt8 = 0, d: UInt8 = 0; var e: UInt16 = 0 }
    private struct Limits { var a: UInt16 = 0, b: UInt16 = 0; var c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct KeyInfo { var size: UInt32 = 0, type: UInt32 = 0; var attributes: UInt8 = 0, p0: UInt8 = 0, p1: UInt8 = 0, p2: UInt8 = 0 }
    private struct Param {
        var key: UInt32 = 0
        var version = Version()
        var limits = Limits()
        var info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var connection: io_connect_t = 0
    private var cpuKeys: [UInt32] = []
    private var gpuKeys: [UInt32] = []
    private var fanKeys: [UInt32] = []

    init() {
        guard MemoryLayout<Param>.stride == 80 else { return }   // the layout the driver expects
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { connection = 0; return }
        // Sensor names change with every chip: Tp/Te are CPU cores and Tg is the GPU.
        for i in 0..<keyCount {
            var p = Param(); p.command = 8; p.index = UInt32(i)
            guard let key = call(p)?.key else { continue }
            switch Self.name(key).prefix(2) {
            case "Tp", "Te": cpuKeys.append(key)
            case "Tg": gpuKeys.append(key)
            default: break
            }
        }
        for n in 0..<9 {
            let key = Self.code("F\(n)Ac")
            if number(key) != nil { fanKeys.append(key) }
        }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    var hasFan: Bool { !fanKeys.isEmpty }
    var cpuTemp: Double? { average(cpuKeys) }
    var gpuTemp: Double? { average(gpuKeys) }
    /// With two fans, the fastest one.
    var fan: Double? { fanKeys.compactMap(number).max() }
    var power: Double? { number(Self.code("PSTR")) }
    /// Slowest and fastest speed the hardware allows.
    var fanRange: ClosedRange<Double>? {
        guard hasFan, let low = number(Self.code("F0Mn")), let high = number(Self.code("F0Mx")), high > low else { return nil }
        return low...high
    }

    /// Cores that are switched off report nonsense, so only plausible values count.
    private func average(_ keys: [UInt32]) -> Double? {
        let v = keys.compactMap(number).filter { $0 > 10 && $0 < 125 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    private var keyCount: Int {
        guard let b = read(Self.code("#KEY"))?.bytes else { return 0 }
        return b.reduce(0) { $0 << 8 | Int($1) }
    }

    private func number(_ key: UInt32) -> Double? {
        guard let v = read(key), v.type == Self.code("flt "), v.bytes.count == 4 else { return nil }
        let f = v.bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
        return f.isFinite ? Double(f) : nil
    }

    // MARK: Fan control (used by the helper; writing fails without root)

    var fanCount: Int { fanKeys.count }

    func range(_ fan: Int) -> ClosedRange<Double>? {
        guard let low = number(Self.code("F\(fan)Mn")), let high = number(Self.code("F\(fan)Mx")), high > low else { return nil }
        return low...high
    }

    /// True while some app, and not macOS, decides the speed.
    func isManual(_ fan: Int) -> Bool { modeKey(fan).flatMap(read)?.bytes.first == 1 }
    var fanIsManual: Bool { (0..<fanCount).contains(where: isManual) }

    func target(_ fan: Int) -> Double? { number(Self.code("F\(fan)Tg")) }

    func setTarget(_ fan: Int, _ rpm: Double) -> Bool {
        withUnsafeBytes(of: Float(rpm)) { write(Self.code("F\(fan)Tg"), Array($0)) }
    }

    func setManual(_ fan: Int, _ on: Bool) -> Bool { modeKey(fan).map { write($0, [on ? 1 : 0]) } ?? false }

    /// Some chips refuse manual mode until this is set; others do not have it.
    var lock: Bool? { read(Self.code("Ftst")).map { $0.bytes.first == 1 } }
    func setLock(_ on: Bool) -> Bool { write(Self.code("Ftst"), [on ? 1 : 0]) }

    /// The last letters are lowercase on the newest chips.
    private func modeKey(_ fan: Int) -> UInt32? {
        ["F\(fan)Md", "F\(fan)md"].map(Self.code).first { read($0) != nil }
    }

    private func write(_ key: UInt32, _ bytes: [UInt8]) -> Bool {
        var p = Param(); p.key = key; p.command = 9
        guard let info = call(p)?.info, Int(info.size) == bytes.count else { return false }
        p.info.size = info.size; p.command = 6
        withUnsafeMutableBytes(of: &p.bytes) { $0.copyBytes(from: bytes) }
        return call(p) != nil
    }

    private func read(_ key: UInt32) -> (type: UInt32, bytes: [UInt8])? {
        var p = Param(); p.key = key; p.command = 9
        guard let info = call(p)?.info else { return nil }
        p.info.size = info.size; p.command = 5
        guard let out = call(p) else { return nil }
        return (info.type, withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(min(32, info.size)))) })
    }

    private func call(_ input: Param) -> Param? {
        guard connection != 0 else { return nil }
        var i = input, o = Param(), size = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(connection, 2, &i, size, &o, &size)
        return r == KERN_SUCCESS && o.result == 0 ? o : nil
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func name(_ v: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) }, as: UTF8.self)
    }
}
