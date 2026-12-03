import AppKit
import MacsomniaCore
import SwiftUI

@main
@MainActor
struct MacsomniaApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = SleepController(service: TouchIDPowerService())
    let monitor = LidSleepMonitor()
    let setup = TouchIDSetup()
    private var refreshTask: Task<Void, Never>?
    private var statusPopover: StatusPopoverController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--diagnostics") {
            let state = LidState.read()
            print("Lid closed: \(String(describing: state.closed)); Sleep disabled: \(String(describing: state.sleepDisabled)); Native lid sleep: \(String(describing: state.nativeLidSleep))")
            print("Touch ID configured for this build: \(HelperClient().isConfigured())")
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--security-check") {
            Task {
                print("Security setup status: \(await HelperClient().setupHealth())")
                do {
                    _ = try SigningIdentity.verifiedRunningApp()
                    try await HelperClient().ping()
                    print("PASS: running app identity, protected configuration and authenticated XPC peer verified.")
                } catch { print("FAIL: \(error.localizedDescription)") }
                NSApp.terminate(nil)
            }
            return
        }
        // Reopening the same bundle must not create duplicate menu bar controls.
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.macsomnia.app").count > 1 {
            NSApp.terminate(nil)
            return
        }
        statusPopover = StatusPopoverController(controller: controller, monitor: monitor, setup: setup)
        monitor.start()
        refreshTask = Task {
            if CommandLine.arguments.contains("--upgrade-helper") { await setup.install(confirm: false) }
            var cycles = 0
            while !Task.isCancelled {
                await controller.refresh()
                if cycles % 6 == 0 && !controller.isChanging { await setup.check() }
                cycles += 1
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
    }
}

struct SleepPanel: View {
    @ObservedObject var controller: SleepController
    @ObservedObject var monitor: LidSleepMonitor
    @ObservedObject var setup: TouchIDSetup

    @ObservedObject var navigation: PanelNavigation

    private var needsAttention: Bool {
        controller.message != nil || monitor.errorMessage != nil || controller.sleepDisabled == nil
            || [.notInstalled, .repairNeeded, .installing, .reopenApp].contains(setup.health)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if navigation.showingSettings {
                settingsPanel
            } else {
                mainPanel
            }

            HStack {
                Button { navigation.showingSettings.toggle() } label: {
                    Image(systemName: navigation.showingSettings ? "chevron.left" : "gearshape")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            if !navigation.showingSettings && needsAttention {
                                Circle().fill(.orange).frame(width: 6, height: 6)
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .accessibilityLabel(navigation.showingSettings ? "Back to Keep awake" : "Settings")
                .help(navigation.showingSettings ? "Back" : needsAttention ? "Settings — attention needed" : "Settings")
                Spacer()
                Button { Task { await requestQuit() } } label: {
                    Image(systemName: "power")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Quit Macsomnia")
                .help("Quit Macsomnia")
                .disabled(controller.isChanging || setup.busy)
            }
            .buttonStyle(.plain)
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: navigation.panelSize.width, height: navigation.panelSize.height, alignment: .top)
        .task { await controller.refresh(); if !controller.isChanging { await setup.check() } }
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: controller.symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(controller.sleepDisabled == true ? Color.orange : Color.secondary)
                    .frame(width: 36, height: 36)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Macsomnia").font(.headline)
                    Text(setup.busy ? "Waiting for administrator approval…"
                         : controller.isChanging ? "Waiting for authentication…" : controller.statusText)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Keep awake", isOn: Binding(
                    get: { controller.sleepDisabled ?? false },
                    set: { enabled in Task { await controller.setKeepAwake(enabled) } }
                ))
                .toggleStyle(.switch)
                .font(.system(size: 14, weight: .semibold))
                .disabled(controller.isChanging || setup.busy || !setup.configured || controller.sleepDisabled == nil)
                .accessibilityHint(setup.configured
                    ? "Use Touch ID or your Mac password. Changes system sleep on battery and charger."
                    : "Open Settings to complete or repair security setup.")
                .help(setup.configured ? "Keep your Mac awake with the lid closed" : "Open Settings to check security setup")

                Text(controller.sleepDisabled == true
                     ? "Stays awake with the lid closed, on battery or charger."
                     : "Sleeps on lid close, with or without an external display. Keep Macsomnia running for this protection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(setup.health.statusText, systemImage: "touchid")
                        HStack {
                            Button(setup.health.actionTitle) { Task { await setup.install() } }
                                .disabled([.checking, .installing, .reopenApp].contains(setup.health))
                            if setup.configured {
                                Spacer()
                                Button("Remove…") { Task { await setup.uninstall() } }
                            }
                        }
                        .disabled(setup.busy || controller.isChanging)
                        if let message = setup.message {
                            Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }

                    if controller.isChanging || setup.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(setup.busy ? "Complete the administrator setup." : "Authenticate in the macOS prompt.")
                        }
                        .foregroundStyle(.secondary)
                    }
                    if let message = controller.message {
                        Text(message).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    if let error = monitor.errorMessage {
                        Text(error).foregroundStyle(.orange).textSelection(.enabled)
                    }

                    Divider()
                    Button {
                        Task {
                            await controller.refresh()
                            await setup.check(automaticallyPrompt: false)
                        }
                    } label: {
                        Label("Refresh status", systemImage: "arrow.clockwise")
                    }
                    .disabled(controller.isChanging || setup.busy)
                    Button("Open Lock Screen settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Text(controller.sleepDisabled == nil
                         ? "Couldn’t read the current sleep setting. Refresh to try again."
                         : "The Keep awake setting persists after quitting. Screen locking follows your Mac’s Lock Screen settings.")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // A scroll view has no useful intrinsic content height. Give it a real
            // viewport immediately; measuring inside a collapsed viewport can
            // leave the settings permanently clipped to a single point.
            .frame(height: navigation.settingsViewportHeight)
        }
    }

    @MainActor
    private func requestQuit() async {
        await controller.refresh()
        guard controller.sleepDisabled != false else {
            let alert = NSAlert()
            alert.messageText = "Quit lid-close protection?"
            alert.informativeText = "Keep awake will stay off, but Macsomnia can only enforce sleep with an external display while it is running."
            alert.addButton(withTitle: "Keep Running")
            alert.addButton(withTitle: "Quit")
            if alert.runModal() == .alertSecondButtonReturn { NSApp.terminate(nil) }
            return
        }
        let alert = NSAlert()
        alert.messageText = controller.sleepDisabled == true ? "Keep your Mac awake after quitting?" : "The sleep setting couldn’t be verified."
        alert.informativeText = "Quitting Macsomnia does not change the system sleep setting."
        if controller.sleepDisabled == true {
            alert.addButton(withTitle: "Turn Off and Quit")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit and Keep Awake")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if await controller.setKeepAwake(false) { NSApp.terminate(nil) }
            case .alertThirdButtonReturn:
                NSApp.terminate(nil)
            default: break
            }
        } else {
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Anyway")
            if alert.runModal() == .alertSecondButtonReturn { NSApp.terminate(nil) }
        }
    }
}
