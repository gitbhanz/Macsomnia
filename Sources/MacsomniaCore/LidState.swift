import Foundation
import IOKit

public struct LidState: Equatable, Sendable {
    public let closed: Bool?
    public let sleepDisabled: Bool?
    public let nativeLidSleep: Bool?

    public init(closed: Bool?, sleepDisabled: Bool?, nativeLidSleep: Bool?) {
        self.closed = closed
        self.sleepDisabled = sleepDisabled
        self.nativeLidSleep = nativeLidSleep
    }

    public static func read() -> LidState {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else {
            return LidState(closed: nil, sleepDisabled: nil, nativeLidSleep: nil)
        }
        defer { IOObjectRelease(service) }
        func flag(_ name: String) -> Bool? {
            IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        }
        return LidState(closed: flag("AppleClamshellState"), sleepDisabled: flag("SleepDisabled"),
                        nativeLidSleep: flag("AppleClamshellCausesSleep"))
    }
}

public struct LidSleepPolicy: Sendable {
    private var previous: LidState?
    private var lastRequest: TimeInterval?
    private var wakePending = false
    public init() {}

    public mutating func didWake() { wakePending = true }

    public mutating func shouldSleep(_ state: LidState, uptime: TimeInterval) -> Bool {
        defer { previous = state }
        guard state.closed == true, state.sleepDisabled == false else {
            wakePending = false
            return false
        }
        let transitioned = previous?.closed != true || previous?.sleepDisabled != false
        // External-display mode is intentionally NOT a veto: off means sleep on lid close.
        guard transitioned || wakePending else { return false }
        if let lastRequest, uptime - lastRequest < 5 {
            wakePending = true
            return false
        }
        lastRequest = uptime
        wakePending = false
        return true
    }
}
