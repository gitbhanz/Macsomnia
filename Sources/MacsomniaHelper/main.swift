import Foundation
import MacsomniaCore
import SystemConfiguration

func consoleUserID() -> uid_t? {
    var uid: uid_t = 0
    guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil, uid >= 500 else { return nil }
    return uid
}

func run(_ path: String, _ arguments: [String], allowFailure: Bool = false) throws {
    do { _ = try BoundedProcess.run(path, arguments) }
    catch { if !allowFailure { throw error } }
}

func install(app: URL, userID: uid_t, expectedClientHash: String, enrollment: Enrollment) throws {
    guard consoleUserID() == userID else { throw PowerError.commandFailed("Setup must be authorized by the active Mac user.") }
    let stagedDirectory = try ProtectedFiles.directory(app.path)
    close(stagedDirectory)
    let hash = try SigningIdentity.hash(at: app, identifier: "local.macsomnia.app")
    guard hash == expectedClientHash else { throw SecurityFailure.rejected("Staged app differs from the approved running app.") }
    let bundledHelper = app.appendingPathComponent("Contents/Library/Helpers/MacsomniaHelper")
    let expectedHelperHash = try SigningIdentity.hash(at: bundledHelper, identifier: HelperIdentity.label)
    let runningHash = try SigningIdentity.runningHash()
    guard expectedHelperHash == runningHash else { throw PowerError.commandFailed("The installer and app versions do not match.") }
    let configuration = HelperConfiguration(clientHash: hash, userID: userID, helperHash: runningHash, enrollment: enrollment)
    guard configuration.valid else { throw PowerError.commandFailed("Invalid setup identity.") }

    let fm = FileManager.default
    for path in [HelperIdentity.directory, "/Library/LaunchDaemons"] {
        let descriptor = try ProtectedFiles.directory(path); close(descriptor)
    }
    let paths = [HelperIdentity.executable, HelperIdentity.configuration, HelperIdentity.launchDaemon]
    let backup: [Data?] = try paths.map { path in
        var metadata = stat()
        if lstat(path, &metadata) != 0 {
            guard errno == ENOENT else { throw SecurityFailure.rejected("Cannot inspect existing helper files.") }
            return nil
        }
        return try ProtectedFiles.read(path, maximum: path == HelperIdentity.executable ? 16 * 1024 * 1024 : 32768)
    }
    try run("/bin/launchctl", ["bootout", "system/" + HelperIdentity.label], allowFailure: true)
    do {
        try ProtectedFiles.read(bundledHelper.path, maximum: 16 * 1024 * 1024)
            .write(to: URL(fileURLWithPath: HelperIdentity.executable), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: HelperIdentity.executable)
        guard try SigningIdentity.hash(at: URL(fileURLWithPath: HelperIdentity.executable), identifier: HelperIdentity.label) == runningHash else {
            throw PowerError.commandFailed("The helper changed during installation. Setup stopped.")
        }
        try JSONEncoder().encode(configuration).write(to: URL(fileURLWithPath: HelperIdentity.configuration), options: .atomic)
        let job: [String: Any] = [
            "Label": HelperIdentity.label,
            "ProgramArguments": [HelperIdentity.executable, "--serve"],
            "MachServices": [HelperIdentity.label: true],
            "RunAtLoad": false,
            "ProcessType": "Background",
            "EnvironmentVariables": BoundedProcess.environment,
            "Umask": 0o077
        ]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: HelperIdentity.launchDaemon), options: .atomic)
        for path in [HelperIdentity.configuration, HelperIdentity.launchDaemon] {
            try fm.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: path)
        }
        try run("/bin/launchctl", ["bootstrap", "system", HelperIdentity.launchDaemon])
    } catch {
        // Restore an older working setup if registration or file installation fails.
        for (index, path) in paths.enumerated() {
            if let data = backup[index] {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
                try? fm.setAttributes([.posixPermissions: index == 0 ? 0o755 : 0o644,
                                      .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: path)
            } else { try? fm.removeItem(atPath: path) }
        }
        if backup[2] != nil { try? run("/bin/launchctl", ["bootstrap", "system", HelperIdentity.launchDaemon]) }
        throw error
    }
}

final class HelperLimits: @unchecked Sendable {
    private let lock = NSLock()
    private var connections = Set<UUID>()
    private var lastMutation: TimeInterval = 0
    private var lastActivity = SecurityClock.now
    func accept(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard connections.count < 8 else { return false }
        connections.insert(id); lastActivity = SecurityClock.now
        return true
    }
    func release(_ id: UUID) { lock.lock(); connections.remove(id); lastActivity = SecurityClock.now; lock.unlock() }
    func idle() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return connections.isEmpty && SecurityClock.now - lastActivity > 60
    }
    func change(_ disabled: Bool, userID: uid_t) throws {
        lock.lock(); defer { lock.unlock() }
        let now = SecurityClock.now
        guard consoleUserID() == userID, now - lastMutation >= 0.5 else { throw SecurityFailure.rejected("Sleep change not permitted right now.") }
        lastMutation = now; lastActivity = now
        // Never accept an executable, arguments, shell text, or filesystem path from XPC.
        try run("/usr/bin/pmset", ["-a", "disablesleep", disabled ? "1" : "0"])
    }
}

final class HelperEndpoint: NSObject, MacsomniaHelperProtocol {
    private let configuration: HelperConfiguration
    private let limits: HelperLimits
    private let lock = NSLock()
    private var authorization = ChangeAuthorization()
    private var lastChallenge: TimeInterval = 0
    init(configuration: HelperConfiguration, limits: HelperLimits) { self.configuration = configuration; self.limits = limits }
    func ping(reply: @escaping (String) -> Void) { reply(HelperIdentity.version) }
    func beginChange(_ disabled: Bool, reply: @escaping (Data?, String?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        let now = SecurityClock.now
        guard consoleUserID() == configuration.userID, now - lastChallenge >= 0.5 else {
            reply(nil, "Authorization request not permitted right now."); return
        }
        do {
            lastChallenge = now
            reply(try authorization.issue(disabled: disabled, now: now), nil)
        } catch { reply(nil, error.localizedDescription) }
    }
    func completeChange(_ signature: Data, reply: @escaping (String?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        do {
            let disabled = try authorization.consume(signature: signature, publicKey: configuration.enrollment.publicKey,
                                                      now: SecurityClock.now)
            try limits.change(disabled, userID: configuration.userID)
            reply(nil)
        } catch { reply(error.localizedDescription) }
    }
}

// NSXPCConnection supports invalidation from any thread; no other cross-thread access is exposed.
final class ConnectionExpiry: @unchecked Sendable {
    private let connection: NSXPCConnection
    init(_ connection: NSXPCConnection) { self.connection = connection }
    func invalidate() { connection.invalidate() }
}

final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    let configuration: HelperConfiguration
    let limits = HelperLimits()
    init(configuration: HelperConfiguration) { self.configuration = configuration }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == configuration.userID,
              consoleUserID() == configuration.userID else { return false }
        let id = UUID()
        guard limits.accept(id) else { return false }
        connection.invalidationHandler = { [limits] in limits.release(id) }
        connection.setCodeSigningRequirement(configuration.requirement)
        connection.exportedInterface = NSXPCInterface(with: MacsomniaHelperProtocol.self)
        connection.exportedObject = HelperEndpoint(configuration: configuration, limits: limits)
        connection.resume()
        let expiry = ConnectionExpiry(connection)
        DispatchQueue.global().asyncAfter(deadline: .now() + 150) { expiry.invalidate() }
        return true
    }
}

do {
    let args = CommandLine.arguments
    if args.count == 3, args[1] == "--check-app" {
        let app = URL(fileURLWithPath: args[2])
        _ = try SigningIdentity.hash(at: app, identifier: "local.macsomnia.app")
        _ = try SigningIdentity.hash(at: app.appendingPathComponent("Contents/Library/Helpers/MacsomniaHelper"), identifier: HelperIdentity.label)
        print("App and helper signatures are valid, hardened, and eligible for setup.")
        exit(0)
    }
    guard geteuid() == 0 else { throw PowerError.commandFailed("Macsomnia helper requires administrator setup.") }
    umask(0o077)
    if args.count == 6, args[1] == "--install", let uid = UInt32(args[3]),
       args[5].count <= 16384, let data = Data(base64Encoded: args[5]) {
        let enrollment = try JSONDecoder().decode(Enrollment.self, from: data)
        try install(app: URL(fileURLWithPath: args[2]), userID: uid, expectedClientHash: args[4], enrollment: enrollment)
        print("Touch ID helper installed.")
    } else if args.count == 2, args[1] == "--uninstall" {
        for path in [HelperIdentity.directory, "/Library/LaunchDaemons"] {
            let descriptor = try ProtectedFiles.directory(path); close(descriptor)
        }
        try run("/bin/launchctl", ["bootout", "system/" + HelperIdentity.label], allowFailure: true)
        let fm = FileManager.default
        for path in [HelperIdentity.launchDaemon, HelperIdentity.executable, HelperIdentity.configuration] {
            var metadata = stat()
            if lstat(path, &metadata) == 0 {
                _ = try ProtectedFiles.read(path, maximum: path == HelperIdentity.executable ? 16 * 1024 * 1024 : 32768)
                try fm.removeItem(atPath: path)
            }
        }
        // The trusted bootstrap removes the empty directory after its staging/lock cleanup.
        print("Touch ID helper removed. Power settings were not changed.")
    } else if args.count == 2, args[1] == "--serve" {
        let configuration = try HelperConfiguration.installed()
        _ = try ProtectedFiles.read(HelperIdentity.executable, maximum: 16 * 1024 * 1024)
        _ = try ProtectedFiles.read(HelperIdentity.launchDaemon)
        guard try SigningIdentity.runningHash() == configuration.helperHash else { throw SecurityFailure.rejected("Installed helper identity mismatch.") }
        let delegate = HelperDelegate(configuration: configuration)
        let listener = NSXPCListener(machServiceName: HelperIdentity.label)
        listener.delegate = delegate
        listener.setConnectionCodeSigningRequirement(configuration.requirement)
        listener.resume()
        let idleTimer = DispatchSource.makeTimerSource(queue: .global())
        idleTimer.schedule(deadline: .now() + 30, repeating: 30)
        idleTimer.setEventHandler { [limits = delegate.limits] in if limits.idle() { exit(0) } }
        idleTimer.resume()
        withExtendedLifetime((delegate, idleTimer)) { dispatchMain() }
    } else { throw PowerError.commandFailed("Unsupported helper operation.") }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
