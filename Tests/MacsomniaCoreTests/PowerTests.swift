import Foundation
import Testing
@testable import MacsomniaCore

@Test func readsSystemWideFlag() throws {
    #expect(try PowerSettings.parse("System-wide power settings:\n SleepDisabled\t\t1\n") == true)
    #expect(try PowerSettings.parse("System-wide power settings:\n SleepDisabled 0\nCurrently in use:\n sleep 1\n") == false)
}

@Test(arguments: ["", "sleep 0", "SleepDisabled 2", "SleepDisabled 1 extra", "SleepDisabled 0\nSleepDisabled 1"])
func unknownOrAmbiguousOutputIsNotOff(_ output: String) {
    #expect(throws: PowerError.unknownState) { try PowerSettings.parse(output) }
}

@Test func directSystemServiceCannotBypassAuthenticatedHelper() async {
    await #expect(throws: SecurityFailure.rejected("Sleep changes require the authenticated helper.")) {
        try await SystemPowerService().setSleepDisabled(true)
    }
}

private actor FakePowerService: PowerControlling {
    enum Behavior: Sendable { case succeed, cancel, fail, ignore, loseReadAccess }
    var state: Bool
    var behavior: Behavior = .succeed
    var readable = true
    var writes: [Bool] = []

    init(state: Bool) { self.state = state }
    func configure(_ behavior: Behavior) { self.behavior = behavior }
    func setExternalState(_ value: Bool) { state = value }
    func setReadable(_ value: Bool) { readable = value }
    func readSleepDisabled() async throws -> Bool {
        guard readable else { throw PowerError.unknownState }
        return state
    }
    func setSleepDisabled(_ disabled: Bool) async throws {
        writes.append(disabled)
        switch behavior {
        case .succeed: state = disabled
        case .cancel: throw PowerError.cancelled
        case .fail: throw PowerError.commandFailed("Permission denied")
        case .ignore: break
        case .loseReadAccess:
            state = disabled
            readable = false
        }
    }
}

@Test @MainActor func startupAndRefreshFollowSystemWithoutWriting() async {
    let service = FakePowerService(state: true)
    let controller = SleepController(service: service)
    #expect(controller.sleepDisabled == nil)
    await controller.refresh()
    #expect(controller.sleepDisabled == true)
    await service.setExternalState(false)
    await controller.refresh()
    #expect(controller.sleepDisabled == false)
    #expect(await service.writes.isEmpty)
}

@Test @MainActor func bothDirectionsAreVerified() async {
    let service = FakePowerService(state: false)
    let controller = SleepController(service: service)
    await controller.refresh()
    #expect(await controller.setKeepAwake(true))
    #expect(controller.sleepDisabled == true)
    #expect(await controller.setKeepAwake(false))
    #expect(controller.sleepDisabled == false)
    #expect(await service.writes == [true, false])
    #expect(!controller.isChanging)
    #expect(controller.message == nil)
}

@Test @MainActor func cancellationPreservesActualState() async {
    let service = FakePowerService(state: true)
    await service.configure(.cancel)
    let controller = SleepController(service: service)
    await controller.refresh()
    #expect(await controller.setKeepAwake(false) == false)
    #expect(controller.sleepDisabled == true)
    #expect(controller.message == PowerError.cancelled.localizedDescription)
    #expect(!controller.isChanging)
}

@Test @MainActor func unsuccessfulCommandDoesNotFlipSwitch() async {
    let service = FakePowerService(state: false)
    await service.configure(.fail)
    let controller = SleepController(service: service)
    await controller.refresh()
    #expect(await controller.setKeepAwake(true) == false)
    #expect(controller.sleepDisabled == false)
    #expect(controller.message == "Permission denied")
}

@Test @MainActor func successfulExitAloneDoesNotMeanSettingChanged() async {
    let service = FakePowerService(state: false)
    await service.configure(.ignore)
    let controller = SleepController(service: service)
    await controller.refresh()
    #expect(await controller.setKeepAwake(true) == false)
    #expect(controller.sleepDisabled == false)
    #expect(controller.message == PowerError.verificationFailed.localizedDescription)
}

@Test @MainActor func unavailableStateBlocksChangesAndCanRecover() async {
    let service = FakePowerService(state: true)
    let controller = SleepController(service: service)
    await controller.refresh()
    await service.setReadable(false)
    await controller.refresh()
    #expect(controller.sleepDisabled == nil)
    #expect(await controller.setKeepAwake(false) == false)
    #expect(await service.writes.isEmpty)
    await service.setReadable(true)
    await controller.refresh()
    #expect(controller.sleepDisabled == true)
}

@Test @MainActor func failedVerificationReadShowsUnknownState() async {
    let service = FakePowerService(state: false)
    let controller = SleepController(service: service)
    await controller.refresh()
    await service.configure(.loseReadAccess)
    #expect(await controller.setKeepAwake(true) == false)
    #expect(controller.sleepDisabled == nil)
    #expect(!controller.isChanging)
}

@Test func actualMacSettingIsReadableWithoutChangingIt() async throws {
    _ = try await SystemPowerService().readSleepDisabled()
}
