import AppKit
import IOKit
import IOKit.pwr_mgt
import MacsomniaCore

@MainActor
final class LidSleepMonitor: ObservableObject {
    @Published private(set) var lidState = LidState.read()
    @Published private(set) var errorMessage: String?
    private var policy = LidSleepPolicy()
    private var notificationPort: IONotificationPortRef?
    private var notification: io_object_t = 0
    private var pollTask: Task<Void, Never>?
    private var requestingSleep = false

    func start() {
        guard pollTask == nil else { return }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        if root != 0, let port = IONotificationPortCreate(kIOMainPortDefault) {
            notificationPort = port
            IONotificationPortSetDispatchQueue(port, .main)
            let context = Unmanaged.passUnretained(self).toOpaque()
            IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, _, _ in
                // Re-read on power-domain notifications. The clamshell message macro is not imported by Swift.
                guard let context else { return }
                let monitor = Unmanaged<LidSleepMonitor>.fromOpaque(context).takeUnretainedValue()
                Task { @MainActor in await monitor.check() }
            }, context, &notification)
            IOObjectRelease(root)
        } else if root != 0 { IOObjectRelease(root) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        pollTask = Task {
            while !Task.isCancelled {
                await check()
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
    }

    @objc private func didWake() {
        policy.didWake()
        Task { await check() }
    }

    func check() async {
        lidState = .read()
        guard !requestingSleep,
              policy.shouldSleep(lidState, uptime: ProcessInfo.processInfo.systemUptime) else { return }
        requestingSleep = true
        defer { requestingSleep = false }
        do {
            try await Task.detached {
                // A console user can request sleep. No privileged helper or stored credential is needed.
                // Recheck immediately before the command in case the lid reopened or Keep awake changed.
                let fresh = LidState.read()
                guard fresh.closed == true, fresh.sleepDisabled == false else { return }
                _ = try BoundedProcess.run("/usr/bin/pmset", ["sleepnow"])
            }.value
            errorMessage = nil
        } catch {
            errorMessage = "Couldn’t request sleep on lid close: \(error.localizedDescription)"
            policy.didWake() // Retry while still closed, subject to the policy's rate limit.
        }
    }
}
