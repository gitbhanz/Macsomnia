import CryptoKit
import Darwin
import Foundation
import Testing
@testable import MacsomniaCore

@Test(arguments: [true, false])
func signedChallengeAuthorizesOnlyItsRequestedOperation(_ disabled: Bool) throws {
    let key = P256.Signing.PrivateKey()
    var authorization = ChangeAuthorization()
    let message = try authorization.issue(disabled: disabled, now: 10)
    #expect(ChangeAuthorization.validateMessage(message, disabled: disabled))
    #expect(!ChangeAuthorization.validateMessage(message, disabled: !disabled))
    let signature = try key.signature(for: message).rawRepresentation
    let result = try authorization.consume(signature: signature, publicKey: key.publicKey.rawRepresentation, now: 11)
    #expect(result == disabled)
    #expect(throws: (any Error).self) { try authorization.consume(signature: signature, publicKey: key.publicKey.rawRepresentation, now: 12) }
}

@Test func challengeRejectsWrongKeyAndConsumesFailedAttempt() throws {
    let key = P256.Signing.PrivateKey()
    let other = P256.Signing.PrivateKey()
    var authorization = ChangeAuthorization()
    let message = try authorization.issue(disabled: true, now: 0)
    let forged = try other.signature(for: message).rawRepresentation
    #expect(throws: (any Error).self) { try authorization.consume(signature: forged, publicKey: key.publicKey.rawRepresentation, now: 1) }
    let valid = try key.signature(for: message).rawRepresentation
    #expect(throws: (any Error).self) { try authorization.consume(signature: valid, publicKey: key.publicKey.rawRepresentation, now: 2) }
}

@Test func proofsCannotCrossConnectionsOrReplaceAnOperation() throws {
    let key = P256.Signing.PrivateKey()
    var first = ChangeAuthorization()
    var second = ChangeAuthorization()
    let message = try first.issue(disabled: true, now: 0)
    _ = try second.issue(disabled: true, now: 0)
    let signature = try key.signature(for: message).rawRepresentation
    #expect(throws: (any Error).self) { try second.consume(signature: signature, publicKey: key.publicKey.rawRepresentation, now: 1) }
    _ = try first.issue(disabled: false, now: 2)
    #expect(throws: (any Error).self) { try first.consume(signature: signature, publicKey: key.publicKey.rawRepresentation, now: 3) }
}

@Test func expiredAndUnissuedProofsAreRejected() throws {
    let key = P256.Signing.PrivateKey()
    var authorization = ChangeAuthorization()
    #expect(throws: (any Error).self) { try authorization.consume(signature: Data(repeating: 0, count: 64), publicKey: key.publicKey.rawRepresentation, now: 0) }
    let message = try authorization.issue(disabled: false, now: 0)
    let signature = try key.signature(for: message).rawRepresentation
    #expect(throws: (any Error).self) { try authorization.consume(signature: signature, publicKey: key.publicKey.rawRepresentation, now: ChangeAuthorization.lifetime) }
}

@Test(arguments: [0, 63, 65, 65536])
func malformedProofSizesAreRejected(_ size: Int) throws {
    let key = P256.Signing.PrivateKey()
    var authorization = ChangeAuthorization()
    _ = try authorization.issue(disabled: false, now: 0)
    #expect(throws: (any Error).self) { try authorization.consume(signature: Data(repeating: 1, count: size), publicKey: key.publicKey.rawRepresentation, now: 1) }
}

@Test func staleConfigurationCannotSilentlyDowngradeAuthorization() throws {
    let legacy = Data("{\"clientHash\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"userID\":501}".utf8)
    #expect(throws: (any Error).self) { try JSONDecoder().decode(HelperConfiguration.self, from: legacy) }
}

private func withFixture(_ body: (URL, Int32) throws -> Void) throws {
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let directory = project.appendingPathComponent(".build/security-tests/" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    #expect(descriptor >= 0)
    defer { close(descriptor) }
    try body(directory, descriptor)
}

@Test func protectedReadRejectsSymlinksHardlinksAndFIFOs() throws {
    try withFixture { directory, descriptor in
        let regular = directory.appendingPathComponent("regular")
        try Data("safe".utf8).write(to: regular)
        chmod(regular.path, 0o600)
        #expect(try ProtectedFiles.read(in: descriptor, name: "regular", maximum: 32, owner: getuid()) == Data("safe".utf8))
        let symbolic = directory.appendingPathComponent("symlink").path
        #expect(symlink(regular.path, symbolic) == 0)
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "symlink", maximum: 32, owner: getuid()) }
        #expect(link(regular.path, directory.appendingPathComponent("hardlink").path) == 0)
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "hardlink", maximum: 32, owner: getuid()) }
        #expect(mkfifo(directory.appendingPathComponent("pipe").path, 0o600) == 0)
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "pipe", maximum: 32, owner: getuid()) }
    }
}

@Test func protectedReadRejectsWritePermissionsWrongOwnerAndOversizeData() throws {
    try withFixture { directory, descriptor in
        let file = directory.appendingPathComponent("config")
        try Data(repeating: 1, count: 64).write(to: file)
        chmod(file.path, 0o666)
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "config", maximum: 128, owner: getuid()) }
        chmod(file.path, 0o600)
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "config", maximum: 128, owner: getuid() + 1) }
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "config", maximum: 32, owner: getuid()) }
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "../config", maximum: 128, owner: getuid()) }
    }
}

@Test func protectedReadRejectsUnexpectedACL() throws {
    try withFixture { directory, descriptor in
        let file = directory.appendingPathComponent("config")
        try Data([1]).write(to: file)
        chmod(file.path, 0o600)
        _ = try BoundedProcess.run("/bin/chmod", ["+a", "everyone allow read", file.path])
        #expect(throws: (any Error).self) { try ProtectedFiles.read(in: descriptor, name: "config", maximum: 32, owner: getuid()) }
    }
}

@Test func systemCommandsHaveCleanEnvironmentAndBoundedOutput() throws {
    let environment = try BoundedProcess.run("/usr/bin/env", [])
    #expect(environment.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"))
    #expect(!environment.contains("DYLD_"))
    #expect(!environment.contains("PYTHONPATH="))
    #expect(!environment.contains("BASH_ENV="))
    #expect(throws: SecurityFailure.rejected("System command exceeded its output limit.")) {
        try BoundedProcess.run("/usr/bin/yes", [], maximumOutput: 128)
    }
}

@Test func systemCommandTimeoutStopsTheChild() {
    let start = ProcessInfo.processInfo.systemUptime
    #expect(throws: SecurityFailure.rejected("System command timed out.")) {
        try BoundedProcess.run("/bin/sleep", ["5"], timeout: 0.05)
    }
    #expect(ProcessInfo.processInfo.systemUptime - start < 2)
}

@Test func shellQuotingPreservesMaliciousLookingPathsAsData() throws {
    let input = "/project/it's $(id); `whoami` \"Mac\".app"
    let output = try BoundedProcess.run("/bin/sh", ["-c", "printf '%s' " + SecurityBootstrap.quote(input)])
    #expect(output == input)
}

@Test func bootstrapRejectsInvalidIdentityBeforeAnyProcessRuns() {
    #expect(throws: (any Error).self) {
        try SecurityBootstrap.script(appPath: "/project/App.app", clientHash: "bad\" or true",
                                     helperHash: String(repeating: "b", count: 40), userID: 501, enrollment: nil)
    }
}

@Test func bootstrapAndAppleScriptAreSyntacticallyValidWithoutExecutingSetup() throws {
    let script = try SecurityBootstrap.script(appPath: "/project/it's a $(name).app", clientHash: String(repeating: "a", count: 40),
                                              helperHash: String(repeating: "b", count: 40), userID: 501, enrollment: nil)
    _ = try BoundedProcess.run("/bin/sh", ["-n", "-c", script])
    // Compile-only AppleScript into the project fixture; do not run it or request privileges.
    try withFixture { directory, _ in
        let source = directory.appendingPathComponent("bootstrap.applescript")
        try SecurityBootstrap.appleScript(for: script).write(to: source, atomically: true, encoding: .utf8)
        _ = try BoundedProcess.run("/usr/bin/osacompile", ["-o", directory.appendingPathComponent("bootstrap.scpt").path, source.path])
    }
}
