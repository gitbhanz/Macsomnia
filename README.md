<p align="center">
  <img src="docs/assets/macsomnia-logo.png" alt="Macsomnia moon and star logo" width="120">
</p>

<h1 align="center">Macsomnia</h1>

<p align="center"><strong>Your Mac stays awake. You stay in control.</strong></p>
<p align="center">A tiny, native menu bar app for keeping your Mac awake—even with the lid closed.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-292D3E?logo=apple&logoColor=white" alt="macOS 13 or newer">
  <img src="https://img.shields.io/badge/built_with-Swift-F05138?logo=swift&logoColor=white" alt="Built with Swift">
  <a href="https://github.com/gitbhanz/Macsomnia/actions/workflows/ci.yml"><img src="https://github.com/gitbhanz/Macsomnia/actions/workflows/ci.yml/badge.svg" alt="Build and test"></a>
</p>

<p align="center">
  <a href="#why-macsomnia">Why Macsomnia</a> ·
  <a href="#small-by-design">Footprint</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="docs/USAGE.md">User guide</a>
</p>

---

## Why Macsomnia?

A long download. A local build. A job that should keep running after you close the lid.
Macsomnia puts the sleep switch in your menu bar.

- **Lid closed. Work continues.** Keep your Mac awake on battery or charger.
- **Sleep when you're done.** Turn Keep awake off and Macsomnia requests sleep on lid close, including when a dock or external display is connected.
- **A native Mac experience.** Swift, SwiftUI, and AppKit. A small panel, one clear toggle, and no Dock clutter.
- **Your approval, every time.** Changes use Touch ID or your Mac password through the native macOS prompt.
- **Local from start to finish.** No account, cloud service, analytics, or network calls.
- **Small enough to stay out of the way.** A compact app bundle with no third-party dependencies.

## Small by design

A native app with a small footprint, measured from a local release build.

| What you get | Footprint |
| --- | --- |
| App bundle, including helper | **1.41 MB** |
| Resident memory, median | **55.1 MiB** |
| Average CPU during sample | **0.87%** of one core |
| Third-party dependencies | **0** |
| Accounts or subscriptions | **0** |
| Runtime network calls | **None in the app** |
| Automated checks | **40 passing tests** |

One 30-second sample of v1.2.5 on an Apple M1 running macOS 27.0.
Memory and CPU cover the app process only; RSS includes shared pages and excludes
the helper. These are observations, not peak limits or battery-life claims.

[Measurement method and raw results](docs/FOOTPRINT.md) · [Build and test details](CONTRIBUTING.md)

## Get started

You'll need **macOS 13+**, a **Mac with a Secure Enclave**, and **Xcode or Command Line Tools with Swift 6+**.

```sh
git clone https://github.com/gitbhanz/Macsomnia.git
cd Macsomnia
bash scripts/build.sh
open dist/Macsomnia.app
```

1. Click the moon or sun in the menu bar.
2. Open the **gear → Set up security…** and complete the one-time administrator prompt.
3. Turn on **Keep awake** and approve with Touch ID or your Mac password.

This is currently a **build-from-source release**. The script signs the app locally;
there is no notarized download yet.

## A few things to know

**Keep awake survives quitting.** Turn it off before putting your Mac in a bag.
Keep ventilation clear when using it with the lid closed.

**Lid-close protection needs Macsomnia running.** With Keep awake off, the running
app also requests sleep in external-display mode.

**Sleep and screen locking are separate.** Choose *Immediately* in macOS Lock
Screen settings if you want a password as soon as the screen turns off.

**Updating can require a quick repair.** Security setup is tied to the exact app
build. Reopen after rebuilding, then use **Repair setup…** if prompted.

<details>
<summary><strong>Restore normal sleep or uninstall</strong></summary>

Turn Keep awake off, then use **Settings → Remove…** to remove the helper.
Quit Macsomnia and delete the app.

If the app is unavailable, restore the sleep flag with:

```sh
sudo pmset -a disablesleep 0
```

Removing the helper alone preserves the current power setting.

</details>

## Make it better

Found a bug or have an idea? [Open an issue](https://github.com/gitbhanz/Macsomnia/issues).
Contributions are welcome—start with the [contributor guide](CONTRIBUTING.md).

[Usage and troubleshooting](docs/USAGE.md) · [Security and vulnerability reporting](SECURITY.md)

## License

[MIT](LICENSE) © 2026 gitbhanz.
