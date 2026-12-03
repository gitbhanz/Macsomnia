import Foundation
import Security

@objc public protocol MacsomniaHelperProtocol {
    func ping(reply: @escaping (String) -> Void)
    func beginChange(_ disabled: Bool, reply: @escaping (Data?, String?) -> Void)
    func completeChange(_ signature: Data, reply: @escaping (String?) -> Void)
}

public enum HelperIdentity {
    public static let label = "local.macsomnia.helper"
    public static let directory = "/Library/PrivilegedHelperTools/Macsomnia"
    public static let executable = directory + "/MacsomniaHelper"
    public static let configuration = directory + "/client.json"
    public static let launchDaemon = "/Library/LaunchDaemons/" + label + ".plist"
    public static let version = "3"
}

public struct HelperConfiguration: Codable, Sendable {
    public let clientHash: String
    public let userID: UInt32
    public let schemaVersion: Int
    public let helperHash: String
    public let enrollment: Enrollment
    public init(clientHash: String, userID: UInt32, helperHash: String, enrollment: Enrollment) {
        self.clientHash = clientHash
        self.userID = userID
        self.schemaVersion = 3
        self.helperHash = helperHash
        self.enrollment = enrollment
    }
    public var requirement: String { "identifier \"local.macsomnia.app\" and cdhash H\"\(clientHash)\"" }
    public var valid: Bool {
        schemaVersion == 3 && Self.isHash(clientHash) && Self.isHash(helperHash)
            && userID >= 500 && userID < UInt32.max - 1 && enrollment.valid
    }
    public static func isHash(_ text: String) -> Bool { text.count == 40 && text.allSatisfy { "0123456789abcdef".contains($0) } }
    public static func installed() throws -> HelperConfiguration {
        let value = try JSONDecoder().decode(Self.self, from: ProtectedFiles.read(HelperIdentity.configuration))
        guard !FileManager.default.fileExists(atPath: HelperIdentity.directory + "/.setup.lock") else {
            throw SecurityFailure.rejected("Security setup is still in progress. Wait before trying again.")
        }
        guard value.valid else { throw SecurityFailure.rejected("Helper security setup is invalid. Repair setup before changing sleep.") }
        return value
    }
}

public enum SigningIdentity {
    /// Identity supplied for this running process, not a fresh lookup of its writable pathname.
    public static func runningHash() throws -> String {
        var code: SecCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              // Security's documented API accepts SecCodeRef here despite Swift's static-only parameter type.
              SecCodeCopySigningInformation(unsafeBitCast(code, to: SecStaticCode.self),
                                            SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSDynamicInformation), &information) == errSecSuccess,
              let values = information as? [String: Any], let hash = values[kSecCodeInfoUnique as String] as? Data else {
            throw SecurityFailure.rejected("Cannot verify the running app identity.")
        }
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("cdhash H\"\(hex)\"" as CFString, [], &requirement) == errSecSuccess,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            throw SecurityFailure.rejected("Running code identity changed during verification.")
        }
        return hex
    }
    public static func verifiedRunningApp() throws -> String {
        let running = try runningHash()
        guard try hash(at: Bundle.main.bundleURL, identifier: "local.macsomnia.app") == running else {
            throw SecurityFailure.rejected("Macsomnia changed on disk. Reopen a verified build before setup.")
        }
        return running
    }
    public static func hash(at url: URL, identifier: String) throws -> String {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"\(identifier)\"" as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), requirement) == errSecSuccess else {
            throw PowerError.commandFailed("The Macsomnia code signature is invalid. Rebuild the app before enabling Touch ID.")
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any],
              let flags = values[kSecCodeInfoFlags as String] as? UInt32,
              flags & 0x10000 != 0, // CS_RUNTIME: no debugger or injected unsigned code entitlements.
              let hash = values[kSecCodeInfoUnique as String] as? Data else {
            throw PowerError.commandFailed("Macsomnia must be signed with the hardened runtime before enabling Touch ID.")
        }
        let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
        guard entitlements.isEmpty else {
            throw PowerError.commandFailed("Unexpected code-signing entitlements. This build cannot be used for security setup.")
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
