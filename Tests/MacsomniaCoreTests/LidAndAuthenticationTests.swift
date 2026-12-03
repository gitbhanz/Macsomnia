import Foundation
import CryptoKit
import Testing
@testable import MacsomniaCore

@Test(arguments: [true, false])
func lidClosureSleepsWithOrWithoutNativeClamshellSleep(_ native: Bool) {
    var policy = LidSleepPolicy()
    #expect(false == policy.shouldSleep(LidState(closed: false, sleepDisabled: false, nativeLidSleep: native), uptime: 0))
    #expect(true == policy.shouldSleep(LidState(closed: true, sleepDisabled: false, nativeLidSleep: native), uptime: 1))
    #expect(false == policy.shouldSleep(LidState(closed: true, sleepDisabled: false, nativeLidSleep: native), uptime: 10))
}

@Test func keepAwakeAndUnknownStatesNeverRequestSleep() {
    var policy = LidSleepPolicy()
    for state in [
        LidState(closed: true, sleepDisabled: true, nativeLidSleep: true),
        LidState(closed: true, sleepDisabled: nil, nativeLidSleep: true),
        LidState(closed: nil, sleepDisabled: false, nativeLidSleep: true),
        LidState(closed: false, sleepDisabled: false, nativeLidSleep: false)
    ] { #expect(false == policy.shouldSleep(state, uptime: 100)) }
}

@Test func turningOffWithLidAlreadyClosedRequestsSleep() {
    var policy = LidSleepPolicy()
    #expect(false == policy.shouldSleep(LidState(closed: true, sleepDisabled: true, nativeLidSleep: false), uptime: 0))
    #expect(true == policy.shouldSleep(LidState(closed: true, sleepDisabled: false, nativeLidSleep: false), uptime: 1))
}

@Test func closedLidWakeRequestsSleepAgainWithRateLimit() {
    var policy = LidSleepPolicy()
    let closed = LidState(closed: true, sleepDisabled: false, nativeLidSleep: false)
    #expect(true == policy.shouldSleep(closed, uptime: 0))
    policy.didWake()
    #expect(false == policy.shouldSleep(closed, uptime: 2))
    #expect(true == policy.shouldSleep(closed, uptime: 6))
    #expect(false == policy.shouldSleep(closed, uptime: 12))
}

@Test func reopeningLidCancelsPendingResleep() {
    var policy = LidSleepPolicy()
    let closed = LidState(closed: true, sleepDisabled: false, nativeLidSleep: false)
    #expect(true == policy.shouldSleep(closed, uptime: 0))
    policy.didWake()
    #expect(false == policy.shouldSleep(closed, uptime: 2))
    #expect(false == policy.shouldSleep(LidState(closed: false, sleepDisabled: false, nativeLidSleep: false), uptime: 3))
    #expect(false == policy.shouldSleep(LidState(closed: false, sleepDisabled: false, nativeLidSleep: false), uptime: 7))
    #expect(true == policy.shouldSleep(closed, uptime: 8))
}

private actor AuthRecorder {
    var events: [String] = []
    func record(_ event: String) { events.append(event) }
}
private struct TestAuthentication: UserAuthenticating {
    let recorder: AuthRecorder
    var reject = false
    func sign(_ message: Data, enrollment: Enrollment, reason: String) async throws -> Data {
        await recorder.record("authenticate")
        if reject { throw PowerError.cancelled }
        return Data(repeating: 1, count: 64)
    }
}
private struct TestHelper: PrivilegedPowerTransport {
    let recorder: AuthRecorder
    var ready = true
    var fail = false
    func isConfigured() -> Bool { ready }
    func setSleepDisabled(_ disabled: Bool, authentication: any UserAuthenticating) async throws {
        _ = try await authentication.sign(Data(), enrollment: testEnrollment(), reason: "test")
        await recorder.record("helper:\(disabled)")
        if fail { throw PowerError.commandFailed("Helper unavailable") }
    }
}
private struct TestPasswordService: PowerControlling {
    let recorder: AuthRecorder
    func readSleepDisabled() async throws -> Bool { false }
    func setSleepDisabled(_ disabled: Bool) async throws { await recorder.record("administrator:\(disabled)") }
}

@Test func nativeAuthenticationPrecedesEveryPrivilegedToggle() async throws {
    let recorder = AuthRecorder()
    let service = TouchIDPowerService(system: TestPasswordService(recorder: recorder),
                                     authentication: TestAuthentication(recorder: recorder),
                                     helper: TestHelper(recorder: recorder))
    try await service.setSleepDisabled(true)
    try await service.setSleepDisabled(false)
    #expect(await recorder.events == ["authenticate", "helper:true", "authenticate", "helper:false"])
}

@Test func cancelledTouchIDDoesNotInvokeHelperOrPasswordRetry() async {
    let recorder = AuthRecorder()
    let service = TouchIDPowerService(system: TestPasswordService(recorder: recorder),
                                     authentication: TestAuthentication(recorder: recorder, reject: true),
                                     helper: TestHelper(recorder: recorder))
    await #expect(throws: PowerError.cancelled) { try await service.setSleepDisabled(true) }
    #expect(await recorder.events == ["authenticate"])
}

@Test func unconfiguredTouchIDFailsClosedWithoutAdminDowngrade() async throws {
    let recorder = AuthRecorder()
    let service = TouchIDPowerService(system: TestPasswordService(recorder: recorder),
                                     authentication: TestAuthentication(recorder: recorder),
                                     helper: TestHelper(recorder: recorder, ready: false))
    await #expect(throws: SecurityFailure.rejected("Complete or repair security setup before changing Keep awake.")) {
        try await service.setSleepDisabled(false)
    }
    #expect(await recorder.events.isEmpty)
}

@Test func helperFailureIsSurfacedWithoutAnotherAuthorizationFlow() async {
    let recorder = AuthRecorder()
    let service = TouchIDPowerService(system: TestPasswordService(recorder: recorder),
                                     authentication: TestAuthentication(recorder: recorder),
                                     helper: TestHelper(recorder: recorder, fail: true))
    await #expect(throws: PowerError.commandFailed("Helper unavailable")) { try await service.setSleepDisabled(false) }
    #expect(await recorder.events == ["authenticate", "helper:false"])
}

@Test func helperConfigurationRejectsInjectedRequirementsAndRootUsers() {
    func configuration(_ hash: String, _ userID: UInt32) -> HelperConfiguration {
        HelperConfiguration(clientHash: hash, userID: userID, helperHash: String(repeating: "b", count: 40), enrollment: testEnrollment())
    }
    #expect(configuration(String(repeating: "a", count: 40), 501).valid)
    #expect(!configuration(String(repeating: "a", count: 40), 0).valid)
    #expect(!configuration("abc\" or true", 501).valid)
    #expect(!configuration(String(repeating: "x", count: 40), 501).valid)
}

private func testEnrollment() -> Enrollment {
    Enrollment(publicKey: P256.Signing.PrivateKey().publicKey.rawRepresentation, wrappedKey: Data([1]))
}

@Test func actualLidStateIsReadableWithoutSleeping() {
    let state = LidState.read()
    #expect(state.closed != nil)
    #expect(state.sleepDisabled != nil)
}
