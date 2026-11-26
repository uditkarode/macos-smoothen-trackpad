// Re-times trackpad event streams so that they reach apps and the Dock once per display refresh.
//
// The trackpad reports about 125 times a second. Each stream of trackpad events is held back
// by `delay` (about one report), and on every display refresh the engine sends out the part of
// the movement that happened up to (now - delay), interpolated between the real reports.
import AppKit
import QuartzCore

func field(_ raw: UInt32) -> CGEventField { CGEventField(rawValue: raw)! }

let fEventType = field(55), fGestureHIDType = field(110), fGesturePhase = field(132)

enum Phase { static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4, cancelled: Int64 = 8 }

/// When the trackpad measured the event, in CACurrentMediaTime seconds. Event timestamps are either
/// nanoseconds or mach ticks depending on the source, so both readings are tried against the arrival time.
/// Falls back to the arrival time when neither reading is plausible.
func measuredTime(_ e: CGEvent, arrival: Double) -> Double {
    let ts = e.timestamp
    guard ts != 0 else { return arrival }
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    for t in [Double(ts) / 1e9, Double(ts) * Double(tb.numer) / Double(tb.denom) / 1e9] where t <= arrival && arrival - t < 0.05 {
        return t
    }
    return arrival
}

var traceOn = false

protocol TimedStream: AnyObject {
    var name: String { get }
    var idle: Bool { get }
    func tick(_ tau: Double)
    func flush()
    /// Real events taken in since the last report.
    var realCount: Int { get }
    /// One line for the log, covering the time since the last report.
    func summary(seconds: Double) -> String
    func resetCounts()
}

/// Least-squares quadratic through the points, evaluated at `x` (a straight line for fewer than 4 points).
func extendCurve(times: [Double], values: [Double], at x: Double) -> Double {
    let t0 = times.last!
    let ts = times.map { ($0 - t0) * 1000 }, xm = (x - t0) * 1000
    let n = Double(ts.count)
    var s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0, sv = 0.0, stv = 0.0, st2v = 0.0
    for (t, v) in zip(ts, values) {
        s1 += t; s2 += t * t; s3 += t * t * t; s4 += t * t * t * t
        sv += v; stv += t * v; st2v += t * t * v
    }
    if ts.count >= 4 {
        // normal equations for v = c0 + c1 t + c2 t², solved with Cramer's rule
        func det(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double, _ g: Double, _ h: Double, _ i: Double) -> Double {
            a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        }
        let d = det(n, s1, s2, s1, s2, s3, s2, s3, s4)
        if abs(d) > 1e-9 {
            let c0 = det(sv, s1, s2, stv, s2, s3, st2v, s3, s4) / d
            let c1 = det(n, sv, s2, s1, stv, s3, s2, st2v, s4) / d
            let c2 = det(n, s1, sv, s1, s2, stv, s2, s3, st2v) / d
            return c0 + c1 * xm + c2 * xm * xm
        }
    }
    let d = n * s2 - s1 * s1
    guard ts.count >= 2, abs(d) > 1e-9 else { return values.last! }
    let slope = (n * stv - s1 * sv) / d
    return (sv - slope * s1) / n + slope * xm
}

// MARK: - Streams whose events carry distances (scroll, pinch, rotate)

/// Holds back events that carry distances and replays the distance in display-timed pieces.
/// Events that start or end a phase are sent in order with whatever distance remains up to them.
final class DeltaStream: TimedStream {
    struct Real { let time: Double; let event: CGEvent; let total: [Double]; let changed: Bool }

    /// A distance field. Integer fields only hold whole numbers, so their fractions carry over to the next event.
    struct Field { let field: CGEventField; let isInt: Bool }

    let name: String
    /// In the order they must be set: setting a scroll line delta resets that axis's other delta fields.
    let fields: [Field]
    let isChanged: (CGEvent) -> Bool

    private var queue: [Real] = []
    private var total: [Double]
    private var sent: [Double]
    private var anchor: Real?
    private(set) var realCount = 0, sentCount = 0

    init(name: String, fields: [Field], isChanged: @escaping (CGEvent) -> Bool) {
        self.name = name
        self.fields = fields
        self.isChanged = isChanged
        total = Array(repeating: 0, count: fields.count)
        sent = total
    }

    var idle: Bool { queue.isEmpty }

    func add(_ e: CGEvent, at measured: Double) {
        guard let copy = e.copy() else { return }
        let time = max(measured, queue.last?.time ?? anchor?.time ?? measured)
        let d = fields.map { $0.isInt ? Double(e.getIntegerValueField($0.field)) : e.getDoubleValueField($0.field) }
        total = zip(total, d).map(+)
        queue.append(Real(time: time, event: copy, total: total, changed: isChanged(e)))
        realCount += 1
    }

    func tick(_ tau: Double) {
        while let head = queue.first, head.time <= tau {
            queue.removeFirst()
            if !head.changed { send(head.event, upTo: head.total, timestamp: head.event.timestamp) }
            anchor = head
        }
        guard let a = anchor else { return }
        if let next = queue.first {
            // Each piece is a copy of the "changed" event on either side of it. If neither side is one,
            // for example between the end of one scroll and the start of the next, the movement goes out with `next`.
            guard let base = next.changed ? next.event : a.changed ? a.event : nil else { return }
            let f = next.time > a.time ? min(max((tau - a.time) / (next.time - a.time), 0), 1) : 0
            let target = zip(a.total, next.total).map { $0 + ($1 - $0) * f }
            let (t0, t1) = (a.event.timestamp, next.event.timestamp)
            let ts = t1 > t0 ? t0 + CGEventTimestamp(Double(t1 - t0) * f) : t0
            send(base, upTo: target, timestamp: ts)
        } else if a.changed, a.total != sent {
            send(a.event, upTo: a.total, timestamp: a.event.timestamp)
        }
    }

    func flush() {
        tick(.infinity)
        anchor = nil
    }

    private func send(_ base: CGEvent, upTo target: [Double], timestamp: CGEventTimestamp) {
        guard let e = base.copy() else { return }
        for (i, f) in fields.enumerated() {
            if f.isInt {
                let step = Int64(target[i].rounded()) - Int64(sent[i].rounded())
                e.setIntegerValueField(f.field, value: step)
                sent[i] += Double(step)
            } else {
                e.setDoubleValueField(f.field, value: target[i] - sent[i])
                sent[i] = target[i]
            }
        }
        e.timestamp = timestamp
        // A posted event moves the cursor to its location, so use where the cursor is now.
        if let cursor = CGEvent(source: nil)?.location { e.location = cursor }
        if traceOn {
            print(String(format: "%.4f sent %@ phase %lld/%lld at %.0f,%.0f (cursor %.0f,%.0f)", CACurrentMediaTime(), name,
                         e.getIntegerValueField(.scrollWheelEventScrollPhase), e.getIntegerValueField(.scrollWheelEventMomentumPhase),
                         e.location.x, e.location.y, CGEvent(source: nil)?.location.x ?? -1, CGEvent(source: nil)?.location.y ?? -1))
        }
        // A copy keeps the original sender's process ID; mark it as ours so the tap lets it through.
        e.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
        e.post(tap: .cgSessionEventTap)
        sentCount += 1
    }

    func summary(seconds: Double) -> String {
        String(format: "%@ %.0f/s in, %.0f/s out", name, Double(realCount) / seconds, Double(sentCount) / seconds)
    }

    func resetCounts() { realCount = 0; sentCount = 0 }
}

// MARK: - Dock swipes (Spaces, Mission Control, App Exposé)

/// Dock swipes carry a position (how far the swipe has gone), not a distance per event.
/// The real "began" and "ended" events pass through. Each real "changed" event is held back, and on
/// every display refresh the latest one is sent again with its positions and times interpolated.
final class DockSwipeStream: TimedStream {
    typealias S = SerializedEvent
    struct Sample {
        let time: Double
        let event: SerializedEvent
        /// Event fields, then the same positions in the IOHID record.
        let values: [Double]
        let nanos: UInt64, mach: UInt64
    }

    let name = "dock swipe"
    private var tracking = false
    private var samples: [Sample] = []
    private var lastSent: [Double] = []
    private(set) var realCount = 0, sentCount = 0
    /// Refreshes filled by extending the curve of recent updates because the next update was late.
    private(set) var predicted = 0
    /// Refreshes with nothing sent: before the first update, with no update for longer than `maxLead`, with fingers still.
    private(set) var skippedStart = 0, skippedLate = 0, skippedStill = 0
    /// How far past the newest update to extend the curve. Longer gaps mean the fingers stopped.
    let maxLead = 0.012

    var idle: Bool { !tracking || samples.isEmpty || lastSent == samples.last!.values }

    /// Returns true if the event must be held back.
    func handle(_ e: CGEvent, at measured: Double) -> Bool {
        switch e.getIntegerValueField(fGesturePhase) {
        case Phase.began:
            tracking = true
            samples.removeAll()
            lastSent = []
            return false
        case Phase.changed where tracking:
            guard let s = S(e), let p = s.float(S.fProgress), let x = s.float(S.fPosX), let y = s.float(S.fPosY) else { return false }
            var values = [p, x, y]
            if s.hasIOHID, let hp = s.hidInt32(S.hidProgress), let hx = s.hidInt32(S.hidPosX), let hy = s.hidInt32(S.hidPosY) {
                values += [hp, hx, hy]
            }
            let time = max(measured, samples.last?.time ?? measured)
            samples.append(Sample(time: time, event: s, values: values, nanos: e.timestamp,
                                  mach: UInt64(e.getIntegerValueField(field(UInt32(S.fMachTime))))))
            if samples.count > 8 { samples.removeFirst(samples.count - 8) }
            realCount += 1
            return true
        default:
            tracking = false
            samples.removeAll()
            return false
        }
    }

    func tick(_ tau: Double) {
        guard tracking, let first = samples.first, let last = samples.last else { return }
        guard tau >= first.time else { skippedStart += 1; return }
        var out = last.event
        let values: [Double], nanos: UInt64, mach: UInt64
        var extended = false
        if tau <= last.time {
            let i = samples.firstIndex { $0.time >= tau }!
            let b = samples[i], a = i > 0 ? samples[i - 1] : b
            let f = b.time > a.time ? (tau - a.time) / (b.time - a.time) : 1
            func lerp(_ x: UInt64, _ y: UInt64) -> UInt64 { y > x ? x + UInt64(Double(y - x) * f) : x }
            values = zip(a.values, b.values).map { $0 + ($1 - $0) * f }
            nanos = lerp(a.nanos, b.nanos)
            mach = lerp(a.mach, b.mach)
            out = b.event
        } else if tau - last.time <= maxLead, samples.count >= 3 {
            let recent = samples.suffix(5)
            values = last.values.indices.map { k in extendCurve(times: recent.map(\.time), values: recent.map { $0.values[k] }, at: tau) }
            nanos = last.nanos + UInt64((tau - last.time) * 1e9)
            mach = last.mach + machTicks(tau - last.time)
            extended = true
        } else {
            values = last.values
            nanos = last.nanos
            mach = last.mach
        }
        guard values != lastSent else {
            if tau > last.time { skippedLate += 1 } else { skippedStill += 1 }
            return
        }
        if extended { predicted += 1 }

        out.setFloat(S.fProgress, values[0])
        out.setFloat(S.fPosX, values[1])
        out.setFloat(S.fPosY, values[2])
        out.setInt64(S.fTimestamp, nanos)
        out.setInt64(S.fMachTime, mach)
        if values.count == 6 {
            out.setHIDInt32(S.hidProgress, values[3])
            out.setHIDInt32(S.hidPosX, values[4])
            out.setHIDInt32(S.hidPosY, values[5])
            out.setHIDUInt64(S.hidTimestamp, mach)
        }
        guard let e = out.event() else { return }
        if let cursor = CGEvent(source: nil)?.location { e.location = cursor }
        e.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
        e.post(tap: .cgSessionEventTap)
        if traceOn { print(String(format: "%.4f sent dock progress %.4f / IOHID %.0f", CACurrentMediaTime(), values[0], values.count == 6 ? values[3] : .nan)) }
        lastSent = values
        sentCount += 1
    }

    func flush() { tick(.infinity) }

    func summary(seconds: Double) -> String {
        String(format: "%@ %.0f/s in, %.0f/s out (%d filled by extending the curve; skipped %d at start, %d after a long gap, %d with fingers still)",
               name, Double(realCount) / seconds, Double(sentCount) / seconds, predicted, skippedStart, skippedLate, skippedStill)
    }

    func resetCounts() { realCount = 0; sentCount = 0; predicted = 0; skippedStart = 0; skippedLate = 0; skippedStill = 0 }
}

private let machTicksPerSecond: Double = {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return 1e9 * Double(tb.denom) / Double(tb.numer)
}()

func machTicks(_ seconds: Double) -> UInt64 { UInt64(max(seconds, 0) * machTicksPerSecond) }

// MARK: - Engine

final class Engine: NSObject {
    let delay: Double
    let log: Bool
    let trace: Bool
    var tap: CFMachPort?
    /// When off, every event passes straight through.
    var enabled = true {
        didSet { if !enabled { flushAll() } }
    }
    private var link: CADisplayLink?
    private var lastTick = 0.0
    private var dumpedDock = false
    private var warnedStall = false

    let scroll = DeltaStream(
        name: "scroll",
        fields: [.init(field: .scrollWheelEventDeltaAxis1, isInt: true), .init(field: .scrollWheelEventDeltaAxis2, isInt: true),
                 .init(field: .scrollWheelEventFixedPtDeltaAxis1, isInt: false), .init(field: .scrollWheelEventFixedPtDeltaAxis2, isInt: false),
                 .init(field: .scrollWheelEventPointDeltaAxis1, isInt: true), .init(field: .scrollWheelEventPointDeltaAxis2, isInt: true)],
        isChanged: { $0.getIntegerValueField(.scrollWheelEventScrollPhase) == Phase.changed
                     || $0.getIntegerValueField(.scrollWheelEventMomentumPhase) == 2 })
    let pinch = DeltaStream(name: "pinch", fields: [.init(field: field(113), isInt: false)],
                            isChanged: { $0.getIntegerValueField(fGesturePhase) == Phase.changed })
    let rotate = DeltaStream(name: "rotate", fields: [.init(field: field(114), isInt: false)],
                             isChanged: { $0.getIntegerValueField(fGesturePhase) == Phase.changed })
    let dock = DockSwipeStream()
    private var streams: [TimedStream] { [scroll, pinch, rotate, dock] }
    private var activeSince: Double?
    private var idleSince: Double?
    private var transit: [Double] = []

    /// The measured time shifted by the shortest recent delivery time, so events keep the trackpad's
    /// regular spacing but line up with when they can arrive. `delay` then only has to cover one
    /// report interval plus how late an event arrives compared with the fastest delivery.
    private func streamTime(_ e: CGEvent, arrival: Double) -> Double {
        let measured = measuredTime(e, arrival: arrival)
        transit.append(arrival - measured)
        if transit.count > 64 { transit.removeFirst() }
        return measured + transit.min()!
    }

    init(delay: Double, log: Bool, trace: Bool = false) {
        self.delay = delay
        self.log = log || trace
        self.trace = trace
        traceOn = trace
        super.init()
        // Safety net: if the display link stops firing, held events still go out within 50 ms.
        let watchdog = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.checkStall() }
        RunLoop.main.add(watchdog, forMode: .common)
    }

    func startDisplayLink() {
        link?.invalidate()
        let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == CGMainDisplayID() }
            ?? NSScreen.screens.first
        guard let screen else {
            print("no screen found for the display link")
            return
        }
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.isPaused = streams.allSatisfy(\.idle)
        l.add(to: .main, forMode: .common)
        link = l
        if log { print("display link on \(screen.localizedName)") }
    }

    private func checkStall() {
        let now = CACurrentMediaTime()
        guard !streams.allSatisfy(\.idle), now - lastTick > 0.05 else { return }
        if !warnedStall {
            print(String(format: "display link not firing (paused %@); sending held events from the backup timer", (link?.isPaused ?? true) ? "yes" : "no"))
            warnedStall = true
        }
        advance()
    }

    /// Sends everything that is still held back. Used before exiting.
    func flushAll() { streams.forEach { $0.flush() } }

    /// Event tap entry point. Returns nil for events that are held back.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            streams.forEach { $0.flush() }
            return pass
        }
        if !enabled || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return pass }
        return process(type: type, event: event) ? nil : pass
    }

    /// Takes the event into a stream if it belongs to one. Returns true if the event is held back.
    func process(type: CGEventType, event: CGEvent) -> Bool {
        let arrival = CACurrentMediaTime()
        let now = streamTime(event, arrival: arrival)
        var held = false
        if type == .scrollWheel {
            if event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 {
                scroll.add(event, at: now)
                held = true
            }
        } else {
            switch (event.getIntegerValueField(fEventType), event.getIntegerValueField(fGestureHIDType)) {
            case (29, 8): pinch.add(event, at: now); held = true
            case (29, 5): rotate.add(event, at: now); held = true
            case (30, 23): held = dock.handle(event, at: now)
            default: break
            }
        }
        if held {
            if activeSince == nil {
                activeSince = arrival
                lastTick = arrival
            }
            idleSince = nil
            link?.isPaused = false
        }
        if trace, event.getIntegerValueField(fEventType) == 30, event.getIntegerValueField(fGesturePhase) == Phase.changed, !dumpedDock,
           let d = event.data as Data? {
            dumpedDock = true
            print("real dock changed event, \(d.count) bytes: " + d.map { String(format: "%02x", $0) }.joined())
        }
        if trace {
            let kind = type == .scrollWheel ? "scroll" : "type \(event.getIntegerValueField(fEventType))/hid \(event.getIntegerValueField(fGestureHIDType))"
            let extra = event.getIntegerValueField(fEventType) == 30
                ? String(format: " progress %.4f", event.getDoubleValueField(field(124))) : ""
            print(String(format: "%.4f %@ %@%@ at %.0f,%.0f phase %lld/%lld, measured %.1f ms before arrival",
                         arrival, held ? "held" : "pass", kind, extra, event.location.x, event.location.y,
                         type == .scrollWheel ? event.getIntegerValueField(.scrollWheelEventScrollPhase) : event.getIntegerValueField(fGesturePhase),
                         event.getIntegerValueField(.scrollWheelEventMomentumPhase), (arrival - now) * 1000))
        }
        return held
    }

    @objc private func tick(_ l: CADisplayLink) { advance() }

    private func advance() {
        let now = CACurrentMediaTime()
        lastTick = now
        streams.forEach { $0.tick(now - delay) }
        guard streams.allSatisfy(\.idle) else { idleSince = nil; return }
        // Stop after a short quiet period, so the link isn't stopped and restarted between reports.
        if idleSince == nil { idleSince = now }
        guard now - idleSince! > 0.25 else { return }
        link?.isPaused = true
        if log, let start = activeSince { report(seconds: idleSince! - start) }
        activeSince = nil
        idleSince = nil
    }

    private func report(seconds: Double) {
        let parts = streams.filter { $0.realCount > 0 }.map { $0.summary(seconds: seconds) }
        print(String(format: "%.2f s: ", seconds) + parts.joined(separator: ", "))
        streams.forEach { $0.resetCounts() }
    }
}
