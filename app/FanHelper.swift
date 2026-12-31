// GameBridge — the fan helper, the only part that runs as administrator.
// The app starts it with the user's password and it lives only as long as the app:
// nothing is installed. It reads one line of text (FanRequest) and every speed is kept
// within what the hardware allows. When it ends, for whatever reason, macOS gets the
// fan back: on a normal exit here, and otherwise through "restore", run right after.

import Foundation

struct RealFan: FanHardware {
    let smc = SMC()
    let lockWasOn: Bool
    init() { lockWasOn = smc.lock == true }

    var fans: [ClosedRange<Double>] { (0..<smc.fanCount).compactMap(smc.range) }
    var temperature: Double? { [smc.cpuTemp, smc.gpuTemp].compactMap { $0 }.max() }
    func isManual(_ fan: Int) -> Bool { smc.isManual(fan) }
    func target(_ fan: Int) -> Double? { smc.target(fan) }
    func set(_ fan: Int, _ rpm: Double) -> Bool { smc.setTarget(fan, rpm) }

    private func mode(_ fan: Int) -> FanSwitch {
        FanSwitch(write: { smc.setManual(fan, $0) }, read: { smc.isManual(fan) })
    }

    func take(_ fan: Int) -> Bool {
        if mode(fan).turn(true, within: 3) { return true }
        // Some chips need this first, and then macOS takes a few seconds to let go.
        guard smc.lock != nil, smc.setLock(true) else { return false }
        return mode(fan).turn(true, within: 10)
    }

    func release() {
        for i in 0..<smc.fanCount { _ = mode(i).turn(false, within: 5) }
        if smc.lock == true, !lockWasOn { _ = smc.setLock(false) }
    }
}

@main struct FanHelper {
    static let statusFile = "/var/run/gamebridge-fan"

    static func main() {
        let a = CommandLine.arguments
        guard geteuid() == 0 else { fail("needs administrator rights") }
        switch (a.count, a.dropFirst().first) {
        case (4, "run"):
            guard let app = pid_t(a[3]), app > 1 else { fail("bad process id") }
            run(request: a[2], app: app)
        case (2, "restore"):
            // Only what a helper that died left behind; another app's control is not ours to end.
            guard let s = try? String(contentsOfFile: statusFile, encoding: .utf8) else { return }
            if [.holding, .protecting].contains(FanStatus(text: s)?.state) { RealFan().release() }
            unlink(statusFile)
        default: fail("usage: gamebridge-fan run FILE PID | restore")
        }
    }

    static func fail(_ why: String) -> Never {
        FileHandle.standardError.write(Data("gamebridge-fan: \(why)\n".utf8))
        exit(1)
    }

    static func run(request path: String, app: pid_t) {
        // One helper at a time; the previous one may still be giving the fan back.
        let lock = open("/var/run/gamebridge-fan.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        var tries = 0
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            if lock < 0 || tries > 30 { fail("another GameBridge is controlling the fan") }
            usleep(100_000)
        }
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s) { _ in ending = 1 } }
        signal(SIGPIPE, SIG_IGN)

        let keeper = FanKeeper(RealFan())
        var last = clock()
        while ending == 0, kill(app, 0) == 0 {
            let now = clock()
            let status = keeper.step(read(path), now: now, seconds: now - last)
            last = now
            write(status)
            sleep(1)   // cut short by a signal
        }
        keeper.release()
        unlink(statusFile)
    }

    static func clock() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }

    /// The file belongs to the user: a short plain file, never a link, or it is ignored.
    static func read(_ path: String) -> FanRequest {
        let f = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard f >= 0 else { return .auto }
        defer { close(f) }
        var info = stat()
        guard fstat(f, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .auto }
        var bytes = [UInt8](repeating: 0, count: 64)
        let n = Darwin.read(f, &bytes, bytes.count)
        return n > 0 ? FanRequest(text: String(decoding: bytes.prefix(n), as: UTF8.self)) : .auto
    }

    /// In a folder only administrators can write to; the app just reads it.
    static func write(_ status: FanStatus) {
        let next = statusFile + ".new"
        let f = open(next, O_CREAT | O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard f >= 0 else { return }
        let text = Array(status.text.utf8)
        _ = Darwin.write(f, text, text.count)
        close(f)
        rename(next, statusFile)
    }
}

nonisolated(unsafe) var ending: sig_atomic_t = 0
