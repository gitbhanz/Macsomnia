import CryptoKit
import Foundation
import LocalAuthentication

public protocol UserAuthenticating: Sendable {
    func sign(_ message: Data, enrollment: Enrollment, reason: String) async throws -> Data
}

public struct NativeUserAuthentication: UserAuthenticating {
    public init() {}
    @MainActor public static func enroll() throws -> Enrollment {
        guard SecureEnclave.isAvailable else { throw SecurityFailure.rejected("This security setup requires a Mac with a Secure Enclave.") }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                          [.privateKeyUsage, .userPresence], &error) else {
            throw SecurityFailure.rejected("Couldn’t create user-presence protection for the authorization key.")
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        return Enrollment(publicKey: key.publicKey.rawRepresentation, wrappedKey: key.dataRepresentation)
    }

    @MainActor public func sign(_ message: Data, enrollment: Enrollment, reason: String) async throws -> Data {
        guard enrollment.valid else { throw SecurityFailure.rejected("Invalid authorization key. Repair security setup.") }
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = "Use Mac Password"
        context.touchIDAuthenticationAllowableReuseDuration = 0
        defer { context.invalidate() }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw PowerError.cancelled }
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: enrollment.wrappedKey, authenticationContext: context)
            guard key.publicKey.rawRepresentation == enrollment.publicKey else { throw SecurityFailure.rejected("Authorization key mismatch.") }
            return try key.signature(for: message).rawRepresentation
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            throw PowerError.cancelled
        }
    }
}

public protocol PrivilegedPowerTransport: Sendable {
    func isConfigured() -> Bool
    func setSleepDisabled(_ disabled: Bool, authentication: any UserAuthenticating) async throws
}

public actor TouchIDPowerService: PowerControlling {
    private let system: any PowerControlling
    private let authentication: any UserAuthenticating
    private let helper: any PrivilegedPowerTransport
    public init(system: any PowerControlling = SystemPowerService(), authentication: any UserAuthenticating = NativeUserAuthentication(),
                helper: any PrivilegedPowerTransport = HelperClient()) {
        self.system = system; self.authentication = authentication; self.helper = helper
    }
    public func readSleepDisabled() async throws -> Bool { try await system.readSleepDisabled() }
    public func setSleepDisabled(_ disabled: Bool) async throws {
        guard helper.isConfigured() else { throw SecurityFailure.rejected("Complete or repair security setup before changing Keep awake.") }
        try await helper.setSleepDisabled(disabled, authentication: authentication)
    }
}

public struct HelperClient: PrivilegedPowerTransport {
    public init() {}
    public func isConfigured() -> Bool { (try? configuration()) != nil }
    private func configuration() throws -> HelperConfiguration {
        let configuration = try HelperConfiguration.installed()
        guard configuration.userID == getuid(), try SigningIdentity.verifiedRunningApp() == configuration.clientHash else {
            throw SecurityFailure.rejected("Security setup belongs to a different user or app build. Repair setup.")
        }
        return configuration
    }

    public func setSleepDisabled(_ disabled: Bool, authentication: any UserAuthenticating) async throws {
        let configuration = try configuration()
        let session = XPCSession(configuration: configuration)
        defer { session.close() }
        let challenge: Data = try await session.request { proxy, finish in
            proxy.beginChange(disabled) { challenge, error in
                if let error { finish(.failure(SecurityFailure.rejected(error))) }
                else if let challenge { finish(.success(challenge)) }
                else { finish(.failure(SecurityFailure.rejected("Missing authorization challenge."))) }
            }
        }
        guard ChangeAuthorization.validateMessage(challenge, disabled: disabled) else { throw SecurityFailure.rejected("Invalid helper challenge.") }
        let proof = try await authentication.sign(challenge, enrollment: configuration.enrollment,
                                                reason: disabled ? "authorize keeping your Mac awake" : "authorize restoring sleep on lid close")
        let _: Bool = try await session.request { proxy, finish in
            proxy.completeChange(proof) { error in
                if let error { finish(.failure(SecurityFailure.rejected(error))) }
                else { finish(.success(true)) }
            }
        }
    }

    public func ping() async throws {
        let session = XPCSession(configuration: try configuration())
        defer { session.close() }
        let version: String = try await session.request { proxy, finish in proxy.ping { finish(.success($0)) } }
        guard version == HelperIdentity.version else { throw SecurityFailure.rejected("Helper version mismatch. Repair security setup.") }
    }
}

private final class XPCSession: @unchecked Sendable {
    private let connection: NSXPCConnection
    init(configuration: HelperConfiguration) {
        connection = NSXPCConnection(machServiceName: HelperIdentity.label, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: MacsomniaHelperProtocol.self)
        connection.setCodeSigningRequirement("identifier \"\(HelperIdentity.label)\" and cdhash H\"\(configuration.helperHash)\"")
        connection.resume()
    }
    func close() { connection.invalidate() }
    func request<T: Sendable>(_ send: @escaping @Sendable (any MacsomniaHelperProtocol, @escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let completion = XPCReply(continuation)
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ completion.finish(.failure($0)) }) as? MacsomniaHelperProtocol else {
                completion.finish(.failure(SecurityFailure.rejected("Helper connection unavailable.")))
                return
            }
            send(proxy) { completion.finish($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                completion.finish(.failure(SecurityFailure.rejected("Helper response timed out. Check security setup.")))
            }
        }
    }
}

private final class XPCReply<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
    func finish(_ result: Result<T, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
        pending?.resume(with: result)
    }
}
