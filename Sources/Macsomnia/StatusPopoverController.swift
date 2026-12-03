import AppKit
import Combine
import MacsomniaCore
import SwiftUI

@MainActor
final class PanelNavigation: ObservableObject {
    @Published var showingSettings = false
    @Published var maximumSettingsHeight: CGFloat = 360

    var settingsViewportHeight: CGFloat { min(240, maximumSettingsHeight) }
    var panelSize: CGSize {
        CGSize(width: 350, height: showingSettings ? settingsViewportHeight + 120 : 230)
    }
}

/// Own one transient popover. Never create a detachable or independently positioned window.
@MainActor
final class StatusPopoverController: NSObject, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let navigation = PanelNavigation()
    private var statusSubscription: AnyCancellable?
    private var navigationSubscription: AnyCancellable?
    private var hosting: NSHostingController<SleepPanel>?

    init(controller: SleepController, monitor: LidSleepMonitor, setup: TouchIDSetup) {
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let content = SleepPanel(controller: controller, monitor: monitor, setup: setup,
                                 navigation: navigation)
        let hosting = NSHostingController(rootView: content)
        self.hosting = hosting
        // One explicit size drives both AppKit and SwiftUI. Intrinsic sizing and
        // geometry callbacks can otherwise leave the popover at the previous page's height.
        hosting.sizingOptions = []
        hosting.view.setFrameSize(navigation.panelSize)
        popover.contentViewController = hosting
        popover.contentSize = navigation.panelSize
        navigationSubscription = navigation.objectWillChange.sink { [weak self] _ in
            // objectWillChange arrives before the property is assigned.
            Task { @MainActor [weak self] in self?.resizeForCurrentPage() }
        }

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("Macsomnia")
        }
        updateStatus(controller)
        statusSubscription = controller.objectWillChange.sink { [weak self, weak controller] _ in
            Task { @MainActor in
                guard let controller else { return }
                self?.updateStatus(controller)
            }
        }
    }

    private func updateStatus(_ controller: SleepController) {
        let image = NSImage(systemSymbolName: controller.symbol, accessibilityDescription: controller.statusText)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Macsomnia: \(controller.statusText)"
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button, button.window != nil else { return }
        navigation.showingSettings = false
        if let screen = button.window?.screen {
            navigation.maximumSettingsHeight = max(100, min(360, screen.visibleFrame.height - 160))
        }
        resizeForCurrentPage()
        // Always calculate placement from the current menu-bar button, including after display changes.
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func resizeForCurrentPage() {
        let size = navigation.panelSize
        hosting?.view.setFrameSize(size)
        popover.contentSize = size
        hosting?.view.layoutSubtreeIfNeeded()
    }

    func popoverShouldDetach(_ popover: NSPopover) -> Bool { false }

    func popoverDidClose(_ notification: Notification) {
        navigation.showingSettings = false
    }
}
