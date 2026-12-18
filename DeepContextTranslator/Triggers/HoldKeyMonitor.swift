import AppKit
import CoreGraphics

/// Watches the keyboard and mouse system-wide for the hold-key gesture (SPEC §3.2).
///
/// It uses a *listen-only* CGEventTap: it sees events but can't change or block them, so
/// holding the key never interferes with typing. Creating the tap needs Accessibility access;
/// until it's granted, the monitor checks again every couple of seconds.
@MainActor
final class HoldKeyMonitor {
    /// Called on the main thread when the key has been held for the hold time.
    var onTrigger: () -> Void = {}

    /// Read at every key press, so changes in Settings apply straight away.
    private let holdKey: () -> HoldKey
    private let holdTime: () -> TimeInterval

    private var machine = HoldKeyStateMachine(holdKey: .default)
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    private var timer: DispatchWorkItem?
    private var loggedWaitingForPermission = false

    /// While paused, the tap stays installed but every event is ignored.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            cancelTimer()
            machine.reset()
            Log.holdKey.info("Hold key \(self.isPaused ? "paused" : "resumed", privacy: .public)")
        }
    }

    var isRunning: Bool { tap != nil }

    init(holdKey: @escaping () -> HoldKey, holdTime: @escaping () -> TimeInterval) {
        self.holdKey = holdKey
        self.holdTime = holdTime
    }

    func start() {
        guard tap == nil else { return }
        if installTap() { return }
        // Most likely Accessibility access isn't granted yet. Try again until it is.
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if self.installTap() {
                    timer.invalidate()
                    self.retryTimer = nil
                }
            }
        }
    }

    // MARK: - Event tap

    private func installTap() -> Bool {
        guard Permissions.isAccessibilityTrusted else {
            if !loggedWaitingForPermission {
                Log.holdKey.info("Hold key is off until Accessibility access is granted")
                loggedWaitingForPermission = true
            }
            return false
        }

        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: holdKeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.holdKey.error("Couldn't create the keyboard event tap, although Accessibility access is granted. Try removing the app from System Settings → Accessibility and allowing it again.")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        Log.holdKey.info("Hold key ready: hold \(self.holdKey().displayName, privacy: .public) for \(Int(self.holdTime() * 1000)) ms")
        return true
    }

    /// Called from the tap callback, on the main run loop. Must stay quick: macOS switches
    /// off taps whose callbacks are slow.
    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switched the tap off (SPEC §14). Turn it back on and forget any half-done gesture.
            Log.holdKey.info("Event tap was disabled by macOS (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)); re-enabling it")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            cancelTimer()
            machine.reset()
            return
        default:
            break
        }
        guard !isPaused else { return }

        let input: HoldKeyStateMachine.Event
        switch type {
        case .flagsChanged:
            // Pick up a changed hold key at the start of a gesture.
            if machine.state == .idle { machine.holdKey = holdKey() }
            input = .flagsChanged(keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                                  flags: event.flags.rawValue)
        case .keyDown:
            input = .keyDown
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            input = .mouseDown
        default:
            return
        }
        perform(machine.handle(input))
    }

    private func perform(_ action: HoldKeyStateMachine.Action) {
        switch action {
        case .none:
            break
        case let .startTimer(generation):
            cancelTimer()
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.perform(self.machine.handle(.timerFired(generation: generation)))
                }
            }
            timer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + holdTime(), execute: item)
        case .cancel:
            cancelTimer()
            Log.holdKey.debug("Hold key gesture cancelled")
        case .fire:
            timer = nil
            Log.holdKey.info("Hold key held for \(Int(self.holdTime() * 1000)) ms: looking up")
            onTrigger()
        }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }
}

/// C callback for the event tap. Runs on the main run loop, where the tap's source was added.
private func holdKeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let userInfo {
        let monitor = Unmanaged<HoldKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        MainActor.assumeIsolated {
            monitor.handle(type: type, event: event)
        }
    }
    // Listen-only: the event goes on unchanged whatever we return.
    return Unmanaged.passUnretained(event)
}
