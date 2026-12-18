import Foundation

/// The hold-key gesture (SPEC §3.2), with no timers or event taps, so it can be unit-tested.
///
/// - Pressing the hold key on its own *arms* the gesture; the caller starts a timer.
/// - Pressing any other key, clicking, pressing another modifier, or releasing early *cancels* it.
/// - If the timer fires while still armed, the gesture *fires* once.
/// - After firing or cancelling, nothing happens until the hold key is released.
struct HoldKeyStateMachine {
    enum State: Equatable {
        case idle
        /// Waiting for the hold time. `generation` tells a current timer from a stale one.
        case armed(generation: Int)
        /// Fired, or cancelled: waiting for the hold key to be released.
        case spent
    }

    enum Event: Equatable {
        /// A modifier changed. `keyCode` is the key that changed; `flags` is the full flag set afterwards.
        case flagsChanged(keyCode: Int64, flags: UInt64)
        case keyDown
        case mouseDown
        /// The hold timer for `generation` ran out.
        case timerFired(generation: Int)
    }

    enum Action: Equatable {
        case none
        /// Start a timer for the hold time and send `.timerFired(generation)` when it ends.
        case startTimer(generation: Int)
        /// The gesture was cancelled; any running timer can be dropped.
        case cancel
        /// Translate now.
        case fire
    }

    var holdKey: HoldKey
    private(set) var state: State = .idle
    private var nextGeneration = 0
    /// The physical key the current gesture started with (Left or Right ⌥ for `eitherOption`).
    /// Nil while idle.
    private var activeKey: HoldKey?

    init(holdKey: HoldKey) {
        self.holdKey = holdKey
    }

    mutating func handle(_ event: Event) -> Action {
        switch event {
        case let .flagsChanged(keyCode, flags):
            return handleFlags(keyCode: keyCode, flags: flags)

        case .keyDown, .mouseDown:
            guard case .armed = state else { return .none }
            state = .spent
            return .cancel

        case let .timerFired(generation):
            guard state == .armed(generation: generation) else { return .none }
            state = .spent
            return .fire
        }
    }

    /// Resets to idle, e.g. after pausing or changing the hold key.
    mutating func reset() {
        state = .idle
        activeKey = nil
    }

    private mutating func handleFlags(keyCode: Int64, flags: UInt64) -> Action {
        guard let active = activeKey else {
            // Idle: only arm on one of the hold key's own presses, with no other modifier held,
            // so shortcuts like ⌘⌥ don't trigger a lookup.
            guard let key = holdKey.physicalKeys.first(where: { $0.keyCode == keyCode }),
                  flags & key.deviceMask != 0,
                  !otherModifiersDown(flags, besides: key) else { return .none }
            activeKey = key
            nextGeneration += 1
            state = .armed(generation: nextGeneration)
            return .startTimer(generation: nextGeneration)
        }

        // The key was released (or its bit is gone for any reason): start over.
        guard flags & active.deviceMask != 0 else {
            let wasArmed: Bool
            if case .armed = state { wasArmed = true } else { wasArmed = false }
            reset()
            return wasArmed ? .cancel : .none
        }

        guard case .armed = state else { return .none }
        // Another modifier pressed while holding (the other ⌥ too): a shortcut, not a lookup.
        guard otherModifiersDown(flags, besides: active) else { return .none }
        state = .spent
        return .cancel
    }

    private func otherModifiersDown(_ flags: UInt64, besides key: HoldKey) -> Bool {
        let otherDevice = flags & HoldKey.allDeviceMasks & ~key.deviceMask
        if otherDevice != 0 { return true }
        // Some keyboards and remote tools don't set device bits. Fall back to the generic bit:
        // any generic modifier other than the hold key's own family means another key is down.
        let ownGeneric = Self.genericMask(for: key)
        return flags & HoldKey.genericModifierMask & ~ownGeneric != 0
    }

    private static func genericMask(for key: HoldKey) -> UInt64 {
        switch key {
        case .eitherOption, .rightOption, .leftOption: 0x0008_0000 // maskAlternate
        case .rightCommand, .leftCommand: 0x0010_0000 // maskCommand
        case .rightControl, .leftControl: 0x0004_0000 // maskControl
        case .rightShift, .leftShift: 0x0002_0000     // maskShift
        }
    }
}
