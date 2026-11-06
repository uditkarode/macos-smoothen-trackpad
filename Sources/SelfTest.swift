// Feeds made-up 125 Hz trackpad streams into the engine and measures what a window receives.
import AppKit
import QuartzCore

private final class Receiver: NSView {
    var scrollTimes: [Double] = [], magnifyTimes: [Double] = []
    var scrolled = 0.0, magnified = 0.0
    var debug: [String] = []
    override func scrollWheel(with e: NSEvent) {
        scrollTimes.append(CACurrentMediaTime()); scrolled += e.scrollingDeltaY
        if debug.count < 12, let c = e.cgEvent {
            debug.append(String(format: "ns %.2f precise %d phase %d | line %lld fixed %.3f point %lld", e.scrollingDeltaY, e.hasPreciseScrollingDeltas ? 1 : 0, Int(e.phase.rawValue),
                c.getIntegerValueField(.scrollWheelEventDeltaAxis1), c.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), c.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)))
        }
    }
    override func magnify(with e: NSEvent) { magnifyTimes.append(CACurrentMediaTime()); magnified += e.magnification }
}

private func rate(_ t: [Double]) -> String {
    guard t.count > 2 else { return "\(t.count) events" }
    let gaps = zip(t.dropFirst(), t).map { $0 - $1 }.sorted()
    return String(format: "%d events, %.0f per second, median gap %.2f ms", t.count, Double(t.count - 1) / (t.last! - t.first!), gaps[gaps.count / 2] * 1000)
}

func runSelfTest() -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let p = CGEvent(source: nil)!.location
    let h = NSScreen.screens[0].frame.height
    let w = NSWindow(contentRect: NSRect(x: p.x - 200, y: h - p.y - 150, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
    let v = Receiver(frame: w.contentView!.bounds)
    w.contentView = v
    w.level = .floating
    w.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)

    let external = CommandLine.arguments.contains("external")
    let engine = Engine(delay: 0.010, log: true)
    if !external { engine.startDisplayLink() }

    func scrollEvent(_ phase: Int64, _ px: Int32) -> CGEvent {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: px, wheel2: 0, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        return e
    }
    func pinchEvent(_ phase: Int64, _ m: Double) -> CGEvent {
        let e = CGEvent(source: nil)!
        e.setIntegerValueField(fEventType, value: 29)
        e.setIntegerValueField(fGestureHIDType, value: 8)
        e.setIntegerValueField(fGesturePhase, value: phase)
        e.setDoubleValueField(field(113), value: m)
        return e
    }
    // 125 Hz input: began, 100 changed, ended; first scroll (-5 px each), then pinch (+0.005 each)
    var feed: [(CGEventType, CGEvent)] = [(.scrollWheel, scrollEvent(1, 0))]
    feed += (0..<100).map { _ in (.scrollWheel, scrollEvent(2, -5)) }
    feed += [(.scrollWheel, scrollEvent(4, 0)), (CGEventType(rawValue: 29)!, pinchEvent(1, 0))]
    feed += (0..<100).map { _ in (CGEventType(rawValue: 29)!, pinchEvent(2, 0.005)) }
    feed += [(CGEventType(rawValue: 29)!, pinchEvent(4, 0))]

    var i = 0
    var start: CGEventTimestamp = 0
    let feeder = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    feeder.schedule(deadline: .now() + 0.5, repeating: .milliseconds(8), leeway: .nanoseconds(0))
    feeder.setEventHandler {
        guard i < feed.count else { feeder.cancel(); return }
        if i == 0 { start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
        let (type, e) = feed[i]
        // the trackpad's regular 8 ms measurement grid
        e.timestamp = start + CGEventTimestamp(i) * 8_000_000
        // "external": a separately running engine catches the posted events
        if external || !engine.process(type: type, event: e) { e.post(tap: .cgSessionEventTap) }
        i += 1
    }
    feeder.resume()
    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
        v.debug.forEach { print("  " + $0) }
        print("scroll received: " + rate(v.scrollTimes) + String(format: ", total %.1f px (sent 500)", -v.scrolled))
        print("pinch received: " + rate(v.magnifyTimes) + String(format: ", total %.3f (sent 0.500)", v.magnified))
        exit(0)
    }
    app.run()
    exit(0)
}

/// Posts a made-up 125 Hz scroll stream into the system, for testing a separately running engine.
func runFeed() -> Never {
    var i = 0
    let feeder = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    feeder.schedule(deadline: .now() + 0.2, repeating: .milliseconds(8), leeway: .nanoseconds(0))
    feeder.setEventHandler {
        let phase: Int64 = i == 0 ? 1 : i <= 100 ? 2 : 4
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: phase == 2 ? -5 : 0, wheel2: 0, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.post(tap: .cgSessionEventTap)
        i += 1
        if phase == 4 { exit(0) }
    }
    feeder.resume()
    dispatchMain()
}
