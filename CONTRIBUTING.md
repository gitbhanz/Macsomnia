# Contributing to Macsomnia

Macsomnia is a Swift menu bar app with a privileged helper. Keep changes focused
and explain the user-visible behavior they affect. For a larger change, open an
issue to discuss it before implementation. For suspected vulnerabilities, follow
[SECURITY.md](SECURITY.md).

## Development

Use macOS with Swift 6 or newer and the macOS SDK. Build and test from the
repository root:

```sh
bash scripts/test.sh
bash scripts/build.sh
```

The app bundle is `dist/Macsomnia.app`. Run the bundle rather than `swift run`:
security setup relies on the bundled helper and both code signatures. Build and
test scripts never install the helper or request administrator authorization.
If rebuilding a running app, quit and reopen it before using security setup.
The installed helper is pinned to an exact build, so a new build may require
**Settings → Repair setup…**.

## What to check

- Add behavior tests for changes to sleep policy, state parsing, authorization,
  helper validation, or installation recovery.
- Test UI changes in the menu bar panel, including small screens, keyboard access,
  and accessibility labels. Describe any manual checks in the pull request.
- Keep power changes explicit. Do not add a fallback that bypasses authentication,
  alter unrelated power preferences, or weaken checks to make tests pass.
- Never commit passwords, enrollment files, signing keys, machine logs, local
  paths, or build products.

The GitHub Actions workflow builds and tests on Apple silicon and Intel runners.
It skips only the two live hardware-reading tests:
`actualMacSettingIsReadableWithoutChangingIt` and
`actualLidStateIsReadableWithoutSleeping`. Hosted VMs do not represent a physical
MacBook lid or its power settings. The remaining tests include software-key
authorization tests; they do not exercise physical Touch ID or Secure Enclave
enrollment.

Use a physical Mac with a Secure Enclave for the manual checks in the
[user guide](docs/USAGE.md#manual-verification). State which checks you completed and
which remain untested. Do not use `sudo` to run the test suite or build script.

## Source layout

| Path | Responsibility |
| --- | --- |
| `Sources/Macsomnia/` | AppKit/SwiftUI menu bar UI, setup, and lid monitor |
| `Sources/MacsomniaCore/` | Sleep policy, authentication, signing, XPC client, and protected file access |
| `Sources/MacsomniaHelper/` | Privileged service and install/remove operations |
| `Tests/MacsomniaCoreTests/` | Policy, state, authorization, and filesystem tests |
| `Resources/` | App bundle metadata |
| `scripts/` | Local builds, tests, and generated app icon |

Contributions are provided under the project's [MIT license](LICENSE).
