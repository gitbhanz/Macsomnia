# Security

Macsomnia changes a system-wide power setting through a root helper. Review
changes to its setup, XPC, authentication, and file-handling code with that
privilege boundary in mind. This document describes the design and its limits;
it is not a security certification.

## Reporting a vulnerability

Use GitHub's **Security → Report a vulnerability** on this repository when that
option is available. Do not include credentials, enrollment data, or personal
machine logs. Include the affected revision, reproduction steps, expected and
actual behavior, and likely impact.

If private reporting is unavailable, open an issue asking the maintainer for a
private contact method without posting exploit details. There is no guaranteed
response time. Use the latest source revision; older builds do not have a
separate maintenance policy.

## Privilege and authentication boundaries

- One-time setup uses the native macOS administrator prompt. Macsomnia does not
  collect or store the password and does not modify sudo or PAM configuration.
- The verified running app holds the bootstrap script in memory. Before running
  bundled code as root, it copies the app into protected staging and verifies
  the exact app and helper signing identities.
- Both binaries use ad-hoc signing with the hardened runtime and reject unexpected
  entitlements. The XPC connection pins peer identities, and the helper checks
  the enrolled user and active console session.
- Each toggle requires a fresh operation-specific challenge signed by a Secure
  Enclave key protected by user presence. The helper verifies the signature.
  Challenges expire after 120 seconds including sleep and are consumed on every
  verification attempt.
- The helper accepts only the fixed power operation
  `/usr/bin/pmset -a disablesleep 0` or `1`. Its XPC API accepts no arbitrary
  command strings or executable paths.
- Protected files are checked for ownership, permissions, ACLs, links, type, and
  size. Subprocesses use absolute paths, a restricted environment, output limits,
  and timeouts.

Setup installs:

```text
/Library/PrivilegedHelperTools/Macsomnia/MacsomniaHelper
/Library/PrivilegedHelperTools/Macsomnia/client.json
/Library/LaunchDaemons/local.macsomnia.helper.plist
```

Configuration contains the enrolled user's ID, code hashes, a public key, and a
Secure Enclave-wrapped key handle. It contains no password or biometric template.
Missing, stale, or invalid setup disables toggles until repaired. Rebuilding can
change code hashes and require setup again.

## Limits and recovery

The design addresses unprivileged local processes, including ones running as the
enrolled user. It does not protect against an attacker who already controls root,
the kernel, or administrator authorization. Tests use software keys for proof
validation; physical authentication and Secure Enclave enrollment require manual
checks. Local builds are not Developer ID signed or notarized.

Installation replaces individual files atomically and attempts rollback on caught
failures, but the complete install is not crash-atomic. Power loss, forced
termination, or deadlines may leave partial files or a stale `.setup.lock`.
The app then fails closed. A timeout does not guarantee every descendant process
or cleanup operation has finished.

For a stale lock, have an administrator first establish that no Macsomnia setup,
staged helper, copying, or signature-verification process remains. Inspect the
root-owned helper directory and exact files. Only after confirming the lock is
stale and empty, remove
`/Library/PrivilegedHelperTools/Macsomnia/.setup.lock` using `rmdir` with
administrator authorization, then reopen a verified build and run setup again.
Do not recursively delete the helper directory or bypass unexpected ownership,
ACL, or symlink checks. Do not execute a helper from a writable project path as
root.

Removing the helper or quitting the app preserves the global sleep flag. Turn
**Keep awake** off before uninstalling if you want normal sleep restored, or use:

```sh
sudo pmset -a disablesleep 0
```

This restores the sleep flag; it does not uninstall the helper or change Lock
Screen settings.
