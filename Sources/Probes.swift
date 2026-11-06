// Feasibility checks, run with: open TrackpadSmooth.app --args probe
import AppKit

private func cursor() -> CGPoint { CGEvent(source: nil)!.location }

private func moveCursor(to p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}

/// Can a tap hold back cursor movement? Drops all mouse moves at the given tap level,
/// posts one move of +100 px, and reports how far the cursor went.
private func probeCursor(level: CGEventTapLocation, name: String) {
    let p0 = cursor()
    let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
    guard let tap = CGEvent.tapCreate(tap: level, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: mask, callback: { _, _, _, _ in nil }, userInfo: nil) else {
        print("cursor/\(name): could not create tap")
        return
    }
    let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    moveCursor(to: CGPoint(x: p0.x + 100, y: p0.y))
    CFRunLoopRunInMode(.defaultMode, 0.3, false)
    let moved = cursor().x - p0.x
    CGEvent.tapEnable(tap: tap, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
    print("cursor/\(name): moved \(moved) px while moves were dropped (100 = cannot hold back, 0 = can)")
    moveCursor(to: p0)
    CFRunLoopRunInMode(.defaultMode, 0.2, false)
}

/// A window that counts the scroll and magnify events it receives.
private final class Counter: NSView {
    var scrolls = 0, magnifies = 0
    var scrolled = 0.0, magnified = 0.0
    override func scrollWheel(with e: NSEvent) { scrolls += 1; scrolled += e.scrollingDeltaY }
    override func magnify(with e: NSEvent) { magnifies += 1; magnified += e.magnification }
}

private func gestureEvent(hidType: Int64, phase: Int64, valueField: UInt32, value: Double) -> CGEvent {
    let e = CGEvent(source: nil)!
    e.setIntegerValueField(CGEventField(rawValue: 55)!, value: 29)
    e.setIntegerValueField(CGEventField(rawValue: 110)!, value: hidType)
    e.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
    e.setDoubleValueField(CGEventField(rawValue: valueField)!, value: value)
    return e
}

/// Runs the app's event loop for `seconds` so windows receive their events.
private func pump(_ seconds: Double) {
    let until = Date(timeIntervalSinceNow: seconds)
    while let e = NSApp.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
        NSApp.sendEvent(e)
    }
}

/// Do apps accept synthetic trackpad scroll and pinch events?
private func probeAppEvents() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let p = cursor()
    let screenH = NSScreen.screens[0].frame.height
    let w = NSWindow(contentRect: NSRect(x: p.x - 200, y: screenH - p.y - 150, width: 400, height: 300),
                     styleMask: [.titled], backing: .buffered, defer: false)
    let v = Counter(frame: w.contentView!.bounds)
    w.contentView = v
    w.level = .floating
    w.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    pump(0.5)

    // continuous trackpad-style scroll: began, 10 changed, ended
    for (i, phase) in ([1] + Array(repeating: 2, count: 10) + [4]).enumerated() {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: i == 0 || phase == 4 ? 0 : -10, wheel2: 0, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
        e.post(tap: .cgSessionEventTap)
        pump(0.008)
    }
    // pinch: zoom HID type 8, value field 113
    for phase: Int64 in [1, 2, 2, 2, 2, 4] {
        gestureEvent(hidType: 8, phase: phase, valueField: 113, value: phase == 2 ? 0.05 : 0).post(tap: .cgSessionEventTap)
        pump(0.008)
    }
    pump(0.5)
    print("scroll: window got \(v.scrolls) events, total \(v.scrolled) px (sent 12 events, 100 px)")
    print("pinch: window got \(v.magnifies) events, total \(v.magnified) (sent 6 events, 0.2)")
    w.close()
}

func runProbes() {
    print("accessibility:", AXIsProcessTrusted())
    probeCursor(level: .cghidEventTap, name: "hid tap")
    probeCursor(level: .cgSessionEventTap, name: "session tap")
    probeAppEvents()
    probeOwnEvents()
}

/// Does an event we post carry our process ID when our own tap sees it?
func probeOwnEvents() {
    var seen: [Int64] = []
    let box = UnsafeMutablePointer<[Int64]>.allocate(capacity: 1)
    box.initialize(to: [])
    let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue) | CGEventMask(1 << 29) | CGEventMask(1 << 30)
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                      callback: { _, _, e, ctx in
                                          ctx!.assumingMemoryBound(to: [Int64].self).pointee.append(e.getIntegerValueField(.eventSourceUnixProcessID))
                                          return Unmanaged.passUnretained(e)
                                      }, userInfo: box) else { print("own events: no tap"); return }
    let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0)!
    e.post(tap: .cgSessionEventTap)
    let g = CGEvent(source: nil)!
    g.setIntegerValueField(CGEventField(rawValue: 55)!, value: 29)
    g.post(tap: .cgSessionEventTap)
    CFRunLoopRunInMode(.defaultMode, 0.3, false)
    seen = box.pointee
    print("own events: our pid \(getpid()), tap saw source pids \(seen)")
}
