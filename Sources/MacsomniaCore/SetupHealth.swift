import Foundation

public enum SetupHealth: Equatable, Sendable {
    case checking, ready, notInstalled, repairNeeded, installing, reopenApp

    public var actionTitle: String {
        switch self {
        case .notInstalled: return "Set up security…"
        case .reopenApp: return "Reopen Macsomnia"
        default: return "Repair setup…"
        }
    }

    public var statusText: String {
        switch self {
        case .checking: return "Checking security setup…"
        case .ready: return "Touch ID · Mac password fallback"
        case .notInstalled: return "Security setup required"
        case .repairNeeded: return "Security setup needs repair"
        case .installing: return "Security setup is in progress"
        case .reopenApp: return "App changed on disk. Quit and reopen Macsomnia."
        }
    }
}

/// A dismissal lasts for this launch. Periodic checks must not repeatedly interrupt the user.
public struct RepairPromptPolicy: Sendable {
    private var offered = false
    public init() {}
    public mutating func shouldPrompt(for health: SetupHealth, busy: Bool) -> Bool {
        guard health == .repairNeeded, !busy, !offered else { return false }
        offered = true
        return true
    }
    public mutating func suppressForThisLaunch() { offered = true }
}

extension HelperClient {
    /// Read-only: never enrolls a key, requests authentication, or changes power settings.
    public func setupHealth() async -> SetupHealth {
        // A replaced running app cannot safely repair itself until it is reopened.
        guard (try? SigningIdentity.verifiedRunningApp()) != nil else { return .reopenApp }
        let paths = [HelperIdentity.configuration, HelperIdentity.executable, HelperIdentity.launchDaemon]
        func exists(_ path: String) -> Bool {
            var info = stat()
            return lstat(path, &info) == 0 || errno != ENOENT
        }
        if exists(HelperIdentity.directory + "/.setup.lock") { return .installing }
        guard paths.contains(where: exists) else { return .notInstalled }
        guard paths.allSatisfy(exists), isConfigured() else { return .repairNeeded }
        do { try await ping(); return .ready }
        catch { return .repairNeeded }
    }
}
