// GameBridge — the fan service, the only part that runs as administrator.
// tools/fan.sh installs it once, with the user's password. launchd starts it when the app
// connects to its socket, which only the user who installed it can open, and it leaves on
// its own when nobody is connected. It understands one kind of message (FanRequest) and
// keeps every speed within what the hardware allows. The connection is the lifeline: when
// it closes, because the app quit or crashed, macOS gets the fan back. If the service
// itself dies, launchd starts it again and the first thing it does is give the fan back.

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

@_silgen_name("launch_activate_socket")
func launch_activate_socket(_ name: UnsafePointer<CChar>, _ fds: UnsafeMutablePointer<UnsafeMutablePointer<Int32>?>,
                            _ count: UnsafeMutablePointer<Int>) -> Int32

nonisolated(unsafe) var ending: sig_atomic_t = 0

@main struct FanHelper {
    /// Exists while the fan is ours; one left behind means the service died holding it.
    static let marker = "/var/run/" + fanServiceName + ".holding"

    static func main() {
        switch CommandLine.arguments.dropFirst().first {
        case "version": print(fanServiceVersion)
        case "serve": serve()
        case "release":
            guard geteuid() == 0 else { fail("needs administrator rights") }
            recover()
        default: fail("usage: gamebridge-fan version | serve | release")
        }
    }

    static func fail(_ why: String) -> Never {
        FileHandle.standardError.write(Data("gamebridge-fan: \(why)\n".utf8))
        exit(0)   // not a crash: launchd must not start it again
    }

    static func recover() {
        guard access(marker, F_OK) == 0 else { return }
        RealFan().release()
        unlink(marker)
    }

    static func clock() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }

    static func serve() {
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s) { _ in ending = 1 } }
        signal(SIGPIPE, SIG_IGN)
        recover()
        var list: UnsafeMutablePointer<Int32>?, count = 0
        guard launch_activate_socket("fan", &list, &count) == 0, let listener = list?[0], count > 0 else { fail("only launchd can start this") }

        var idle = clock()
        while ending == 0, clock() - idle < 20 {
            guard readable(listener, 1000) else { continue }
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            attend(client, listener)
            close(client)
            idle = clock()
        }
    }

    /// One app at a time, for as long as it stays connected.
    static func attend(_ client: Int32, _ listener: Int32) {
        _ = fcntl(client, F_SETFL, O_NONBLOCK)
        let keeper = FanKeeper(RealFan())
        var request = FanRequest.auto, line = [UInt8](), last = clock(), next = last
        defer { keeper.release(); unlink(marker) }

        while ending == 0 {
            let now = clock()
            if now >= next {
                if request != .auto { close(open(marker, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)) }
                let status = keeper.step(request, now: now, seconds: now - last)
                if status.state == .auto { unlink(marker) }
                last = now; next = now + 1
                guard send(status, to: client) else { return }
            }
            var polls = [pollfd(fd: client, events: Int16(POLLIN), revents: 0), pollfd(fd: listener, events: Int16(POLLIN), revents: 0)]
            guard poll(&polls, 2, Int32(max(0, min(1, next - clock())) * 1000) + 1) > 0 else { continue }
            if polls[1].revents != 0 {
                let other = accept(listener, nil, nil)
                if other >= 0 { _ = fcntl(other, F_SETFL, O_NONBLOCK); _ = send(FanStatus(state: .busy, level: 0), to: other); close(other) }
            }
            guard polls[0].revents != 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: 256)
            let n = read(client, &bytes, bytes.count)
            if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) { return }
            for b in bytes.prefix(max(0, n)) {
                if b != 0x0A { line.append(b); if line.count > 64 { return }; continue }   // not our app
                let new = FanRequest(text: String(decoding: line, as: UTF8.self))
                line = []
                if new != request { request = new; next = 0 }
            }
        }
    }

    static func readable(_ fd: Int32, _ milliseconds: Int32) -> Bool {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, milliseconds) > 0
    }

    /// A frozen app that stops reading does not matter: the fan keeps following the heat.
    static func send(_ status: FanStatus, to fd: Int32) -> Bool {
        let text = Array((status.text + "\n").utf8)
        return write(fd, text, text.count) >= 0 || errno == EAGAIN || errno == EINTR
    }
}
