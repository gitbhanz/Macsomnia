import Foundation

public enum PowerError: Error, LocalizedError, Equatable, Sendable {
    case unknownState
    case cancelled
    case commandFailed(String)
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .unknownState: "Couldn’t read the Mac’s sleep setting. Try refreshing."
        case .cancelled: "Authorization was cancelled."
        case .commandFailed(let message): message
        case .verificationFailed: "macOS didn’t confirm the requested setting. The current state is shown."
        }
    }
}

public protocol PowerControlling: Sendable {
    func readSleepDisabled() async throws -> Bool
    func setSleepDisabled(_ disabled: Bool) async throws
}

public enum PowerSettings {
    /// Read the system-wide flag, never infer it from idle-sleep timers or assertions.
    public static func parse(_ output: String) throws -> Bool {
        let values = output.split(whereSeparator: \.isNewline).compactMap { line -> Bool? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[0] == "SleepDisabled" else { return nil }
            switch fields[1] {
            case "0": return false
            case "1": return true
            default: return nil
            }
        }
        guard values.count == 1, let value = values.first else { throw PowerError.unknownState }
        return value
    }

}

/// Process work happens on this actor, away from the UI actor.
public actor SystemPowerService: PowerControlling {
    public init() {}

    public func readSleepDisabled() async throws -> Bool {
        try PowerSettings.parse(run("/usr/bin/pmset", arguments: ["-g"]))
    }

    public func setSleepDisabled(_ disabled: Bool) async throws {
        throw SecurityFailure.rejected("Sleep changes require the authenticated helper.")
    }

    private func run(_ executable: String, arguments: [String]) throws -> String {
        try BoundedProcess.run(executable, arguments)
    }
}
