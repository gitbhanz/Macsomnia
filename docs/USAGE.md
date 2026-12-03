# Macsomnia user guide

Keep your Mac awake from the menu bar, including with the lid closed. Turn
**Keep awake** off to restore sleep and let Macsomnia request sleep on lid close,
even with an external display connected.

Macsomnia is a local Swift app with no network access or third-party dependencies.
Each change uses native macOS authentication with Touch ID or your Mac password.

**Source build:** macOS 13 or later, a Mac with a Secure Enclave, and Swift 6 or
newer with the macOS SDK are required. The build script creates an ad-hoc signed
app for the current Mac's architecture. It is not a Developer ID signed or
notarized download.

## Build and open

Install Xcode or the Xcode Command Line Tools with Swift 6 or newer. From a local
copy of this repository:

```sh
swift --version
bash scripts/build.sh
open dist/Macsomnia.app
```

Use the app bundle, rather than `swift run`, so the signed helper and resources
are available. Building does not install the helper or change power settings.

1. Click Macsomnia's sun or moon icon in the menu bar.
2. Open **Settings** using the gear button, then choose **Set up security…**.
3. Complete the native macOS administrator prompt for one-time helper setup.
4. Return to the main panel and toggle **Keep awake**. Authenticate with Touch ID
   or your Mac password.

Setup and helper removal require administrator authorization. The app never
collects or stores your password. A rebuilt app may need **Repair setup…** because
the helper is pinned to the exact build. If the app changed while running, quit
and reopen it first.

## How sleep behaves

| State | Behavior |
| --- | --- |
| Keep awake on | Sets `/usr/bin/pmset -a disablesleep 1` for battery and charger. Macsomnia does not request lid-close sleep. |
| Keep awake off | Sets `/usr/bin/pmset -a disablesleep 0`. While running, Macsomnia requests sleep when the lid closes, including with a dock or external monitor. |
| App quits or is force quit | The global flag stays as set. Extra lid-close monitoring stops. |
| Sleep setting cannot be read | The app shows an unknown state and disables the toggle. |

The app reads the actual power setting at launch, when the panel opens, every
five seconds, and after changes. The lid monitor uses IOKit notifications plus
a one-second fallback check. If the Mac wakes while the lid remains closed and
Keep awake is off, it requests sleep again with a five-second rate limit. Turning
Keep awake off while the lid is already closed also requests sleep. Before each
sleep request, it rechecks both flags.

Opening Macsomnia does not change the global flag, but it can request sleep if
the lid is already closed and Keep awake is off. Idle-sleep timers, network-wake
preferences, battery settings, and unrelated power settings are unchanged.
Launch at login is not enabled automatically.

**Leave ventilation clear when running with the lid closed.** Hardware protections
and low-battery shutdown still apply. Turn Keep awake off before putting the Mac
in a bag.

### Locking the screen

Sleep and screen locking are separate. Locking follows **System Settings → Lock
Screen → Require password after screen saver begins or display is turned off**.
Choose **Immediately** for immediate locking and verify it with a live lid-close
test. Macsomnia's Settings panel includes **Open Lock Screen settings…**; it does
not change this policy.

### Quit, repair, and remove

The power button quits Macsomnia. When Keep awake is on, the quit dialog offers
**Turn Off and Quit**, **Quit and Keep Awake**, or **Cancel**. When it is off,
quitting warns that lid-close protection will stop.

Security setup is checked at launch, when the panel opens, and about every
30 seconds. Missing or invalid setup disables toggles. Outdated setup offers
**Repair Now** or **Later**; Later keeps repair available in Settings. These
checks do not authenticate or change sleep settings on their own.

To uninstall, first turn Keep awake off if you want normal sleep restored. Use
**Settings → Remove…** to remove the helper, quit, and delete the app bundle.
Helper removal preserves the current power flag. To restore normal sleep without
the app:

```sh
sudo pmset -a disablesleep 0
```

See [Security](../SECURITY.md) for installed file locations, authentication design,
reporting vulnerabilities, and interrupted-setup recovery.

## Test

```sh
bash scripts/test.sh
```

Tests cover state parsing, both toggle directions, external changes, authentication
cancellation and failure, lid-close policy, replay and expiry checks, helper
identity validation, protected files, and subprocess limits. Two read-only
integration tests check the current Mac's power flag and IOKit lid state. The
suite never changes power settings, installs the helper, or requests administrator
authorization.

GitHub Actions runs tests and a signed app build on Apple silicon and Intel macOS
runners. It excludes the two live hardware-reading tests because hosted VMs do not
represent a physical MacBook. See [Contributing](../CONTRIBUTING.md) for development
details and the source layout.

## Manual verification

Use a physical Mac with a Secure Enclave and keep the app running:

1. Compare the toggle with `pmset -g`: `SleepDisabled 1` means on.
2. Complete security setup, authorize a toggle with Touch ID, and confirm the
   power flag changes. Repeat using **Use Mac Password**.
3. Cancel another authentication request and confirm the flag stays unchanged.
4. With Keep awake off, close the lid for 15 seconds and reopen it. Verify sleep
   and the lock screen. Repeat with an external display or dock connected.
   `pmset -g log` can help distinguish sleep from a subsequent wake.
5. With Keep awake on, close and reopen the lid. Macsomnia should not request
   sleep. Restore the desired setting afterward.
6. Check helper removal and repair, each quit option, and the Settings panel.

Passing automated tests does not verify physical Touch ID, password fallback,
root-helper installation, actual lid behavior, or effective screen-lock policy.

## License

[MIT](../LICENSE), copyright © 2026 gitbhanz.
