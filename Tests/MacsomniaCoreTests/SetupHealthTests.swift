import Testing
@testable import MacsomniaCore

@Test func repairPromptWaitsUntilRepairIsNeededAndNotBusy() {
    var policy = RepairPromptPolicy()
    for state in [SetupHealth.checking, .ready, .notInstalled, .installing, .reopenApp] {
        let decision6 = !policy.shouldPrompt(for: state, busy: false)
        #expect(decision6)
    }
    let decision8 = !policy.shouldPrompt(for: .repairNeeded, busy: true)
    #expect(decision8)
    let decision9 = policy.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision9)
}

@Test func laterDoesNotCauseRepeatedPromptsFromPeriodicChecks() {
    var policy = RepairPromptPolicy()
    let decision14 = policy.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision14)
    let decision15 = !policy.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision15)
    let decision16 = !policy.shouldPrompt(for: .ready, busy: false)
    #expect(decision16)
    let decision17 = !policy.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision17)
    var nextLaunch = RepairPromptPolicy()
    let decision19 = nextLaunch.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision19)
}

@Test func manualSetupOrRemovalSuppressesAutomaticRepairForThisLaunch() {
    var policy = RepairPromptPolicy()
    policy.suppressForThisLaunch()
    let decision25 = !policy.shouldPrompt(for: .repairNeeded, busy: false)
    #expect(decision25)
}

@Test func brokenSetupRetainsRepairActionInsteadOfFirstInstallAction() {
    #expect(SetupHealth.repairNeeded.actionTitle == "Repair setup…")
    #expect(SetupHealth.notInstalled.actionTitle == "Set up security…")
}
