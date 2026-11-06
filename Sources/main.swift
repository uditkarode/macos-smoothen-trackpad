// TrackpadSmooth: sends trackpad scroll, pinch, rotate and Dock swipe movement once per display refresh.
//
// Usage: TrackpadSmooth [--delay-ms N] [--log] [--trace] [--for SECONDS]
//        TrackpadSmooth probe | selftest [external] | feed
import AppKit
import ApplicationServices

setlinebuf(stdout)
let args = CommandLine.arguments
switch args.dropFirst().first {
case "probe":
    runProbes()
    exit(0)
case "selftest":
    runSelfTest()
case "feed":
    runFeed()
default:
    break
}

var signalSources: [DispatchSourceSignal] = []
let delayMs = args.firstIndex(of: "--delay-ms").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 10
let engine = Engine(delay: delayMs / 1000, log: args.contains("--log"), trace: args.contains("--trace"))

private let callback: CGEventTapCallBack = { _, type, event, _ in engine.handle(type: type, event: event) }

private func installTap() -> Bool {
    let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue) | CGEventMask(1 << 29) | CGEventMask(1 << 30)
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: mask, callback: callback, userInfo: nil) else { return false }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    engine.tap = tap
    return true
}

/// Sends any held events before quitting, so no app is left mid-scroll.
func quit() -> Never {
    engine.flushAll()
    exit(0)
}
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler { quit() }
    source.resume()
    signalSources.append(source)
}
if let i = args.firstIndex(of: "--for"), i + 1 < args.count, let secs = Double(args[i + 1]) {
    DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
        print("stopping after \(secs) s")
        quit()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let menuBar = MenuBar(engine: engine)
engine.startDisplayLink()
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
    engine.startDisplayLink()
}

// Wait for Accessibility permission, then start.
let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
if !AXIsProcessTrustedWithOptions(prompt) { print("waiting for Accessibility permission") }
Timer.scheduledTimer(withTimeInterval: 0, repeats: true) { timer in
    timer.fireDate = .now + 2
    guard AXIsProcessTrusted(), installTap() else { return }
    timer.invalidate()
    print(String(format: "running, delay %.0f ms", delayMs))
}
app.run()
