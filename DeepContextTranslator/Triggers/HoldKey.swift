import CoreGraphics

/// A modifier key the user can hold to translate. Left and right keys are told apart, so e.g.
/// Left ⌥ can be the trigger while Right ⌥ does nothing; `eitherOption` accepts both ⌥ keys.
/// (Fn/Globe is left out on purpose: it can't be watched reliably. See SPEC §14.)
enum HoldKey: String, CaseIterable, Identifiable, Sendable {
    case eitherOption
    case leftOption, rightOption
    case leftCommand, rightCommand
    case leftControl, rightControl
    case leftShift, rightShift

    static let `default` = HoldKey.eitherOption

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .eitherOption: "Either ⌥ Option (left or right)"
        case .rightOption: "Right ⌥ Option"
        case .leftOption: "Left ⌥ Option"
        case .rightCommand: "Right ⌘ Command"
        case .leftCommand: "Left ⌘ Command"
        case .rightControl: "Right ⌃ Control"
        case .leftControl: "Left ⌃ Control"
        case .rightShift: "Right ⇧ Shift"
        case .leftShift: "Left ⇧ Shift"
        }
    }

    /// The physical keys that count as this hold key. A gesture is made with one of them.
    var physicalKeys: [HoldKey] {
        switch self {
        case .eitherOption: [.leftOption, .rightOption]
        default: [self]
        }
    }

    /// Virtual key code macOS reports in `flagsChanged` events for this key
    /// (nil for `eitherOption`, which is two keys).
    var keyCode: Int64? {
        switch self {
        case .eitherOption: nil
        case .rightOption: 61
        case .leftOption: 58
        case .rightCommand: 54
        case .leftCommand: 55
        case .rightControl: 62
        case .leftControl: 59
        case .rightShift: 60
        case .leftShift: 56
        }
    }

    /// The device-specific bit(s) in the event flags that are set while this key is down
    /// (the NX_DEVICE…KEYMASK values from IOKit's IOLLEvent.h).
    var deviceMask: UInt64 {
        switch self {
        case .eitherOption: HoldKey.leftOption.deviceMask | HoldKey.rightOption.deviceMask
        case .leftControl: 0x0000_0001
        case .leftShift: 0x0000_0002
        case .rightShift: 0x0000_0004
        case .leftCommand: 0x0000_0008
        case .rightCommand: 0x0000_0010
        case .leftOption: 0x0000_0020
        case .rightOption: 0x0000_0040
        case .rightControl: 0x0000_2000
        }
    }

    /// All device-specific modifier bits, for checking whether any *other* modifier is down.
    static let allDeviceMasks: UInt64 = allCases.reduce(0) { $0 | $1.deviceMask }

    /// Caps Lock, Fn and the like also live in the flags; a gesture should ignore them,
    /// so only these generic modifier bits count as "another modifier is held".
    static let genericModifierMask: UInt64 =
        CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue |
        CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue
}
