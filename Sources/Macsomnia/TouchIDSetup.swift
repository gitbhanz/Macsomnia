import AppKit
import MacsomniaCore

@MainActor
final class TouchIDSetup: ObservableObject {
    @Published private(set) var health: SetupHealth = .checking
    var configured: Bool { health == .ready }
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var checking = false
    private var promptPolicy = RepairPromptPolicy()

    func check(automaticallyPrompt: Bool = true) async {
        guard !busy, !checking else { return }
        checking = true
        defer { checking = false }
        let result = await inspect()
        guard !busy else { return }
        health = result
        guard automaticallyPrompt, promptPolicy.shouldPrompt(for: result, busy: busy) else { return }
        let alert = NSAlert()
        alert.messageText = "Macsomnia needs a quick repair"
        alert.informativeText = "Security setup no longer matches this app or the helper isn’t responding. This can happen after an update. Repair it to use Keep awake again. macOS will ask for administrator approval. Your current sleep setting won’t change."
        alert.addButton(withTitle: "Repair Now")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            await install(confirm: false)
        } else {
            message = "Repair is needed before changing Keep awake. Choose Repair setup whenever you’re ready."
        }
    }

    private func inspect() async -> SetupHealth {
        await Task.detached { await HelperClient().setupHealth() }.value
    }

    func install(confirm: Bool = true) async {
        guard !busy else { return }
        promptPolicy.suppressForThisLaunch()
        let alert = NSAlert()
        alert.messageText = health == .notInstalled ? "Set up Macsomnia security?" : "Repair Macsomnia security setup?"
        alert.informativeText = "macOS needs administrator authorization to install verified helper code. A Secure Enclave key will require Touch ID or your Mac password for every toggle. The helper only changes Macsomnia’s sleep setting."
        alert.addButton(withTitle: health == .notInstalled ? "Set Up" : "Repair")
        alert.addButton(withTitle: "Cancel")
        if confirm && alert.runModal() != .alertFirstButtonReturn { return }
        busy = true
        defer { busy = false }
        do {
            let script = try bootstrap(enrollment: NativeUserAuthentication.enroll())
            try await Self.authorize(script)
            try await HelperClient().ping()
            message = "Touch ID is ready. Use your Mac password whenever needed."
        } catch {
            let verified = (try? await HelperClient().ping()) != nil
            message = error.localizedDescription + (verified
                ? " The installed helper was rechecked and is available."
                : " Setup completion could not be verified. Changes remain disabled; wait before retrying setup.")
        }
        health = await inspect()
    }

    func uninstall() async {
        guard !busy else { return }
        promptPolicy.suppressForThisLaunch()
        let alert = NSAlert()
        alert.messageText = "Remove Macsomnia’s Touch ID helper?"
        alert.informativeText = "Keep awake changes will be unavailable until you set up the helper again. Your current sleep setting will stay unchanged."
        alert.addButton(withTitle: "Remove Helper")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        defer { busy = false }
        do {
            try await Self.authorize(bootstrap(enrollment: nil))
            message = "Touch ID helper removed."
        } catch {
            message = error.localizedDescription + " Removal could not be confirmed. Wait before retrying; the app has rechecked the installed configuration."
        }
        health = await inspect()
    }

    private func bootstrap(enrollment: Enrollment?) throws -> String {
        let clientHash = try SigningIdentity.verifiedRunningApp()
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/Helpers/MacsomniaHelper")
        let helperHash = try SigningIdentity.hash(at: helper, identifier: HelperIdentity.label)
        return try SecurityBootstrap.script(appPath: Bundle.main.bundlePath, clientHash: clientHash,
                                            helperHash: helperHash, userID: getuid(), enrollment: enrollment)
    }

    nonisolated private static func authorize(_ script: String) async throws {
        try await Task.detached {
            _ = try BoundedProcess.run("/usr/bin/osascript", ["-e", SecurityBootstrap.appleScript(for: script)], timeout: 300)
        }.value
    }
}
