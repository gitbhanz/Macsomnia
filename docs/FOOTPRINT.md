# Footprint measurements

The README uses observations from a locally built release app, not estimated
numbers or comparisons with competing apps. Results vary with macOS, hardware,
app state, and shared framework caching.

## Recorded result — December 3, 2026

Macsomnia 1.2.5, release build, Apple M1 (arm64), macOS 27.0.

| Metric | Observation |
| --- | --- |
| App bundle | 1,413,121 bytes (1.41 MB) |
| App RSS median | 55.1 MiB |
| App RSS range | 50.2–62.7 MiB |
| CPU, one-core basis | 0.866% |
| Sampling | 31 observations across 30.017 seconds |

[Raw measurement data](footprint.json). No UI interactions were scripted during
the sample. The menu's open/closed state was not independently verified. This is
a running-app observation, not a controlled idle benchmark.

## What is measured

- **App size:** the sum of file lengths inside `Macsomnia.app`, including the
  executable, bundled privileged helper, icon, metadata, and signatures. MB uses
  1,000,000 bytes. This excludes source code, compiler caches, and installed helper
  copies. It is not a compressed download size.
- **Resident memory:** the median and range of process RSS samples from `ps`.
  MiB uses 1,048,576 bytes. RSS includes shared resident pages and is not the same
  as Activity Monitor's Memory figure or the app's unique physical footprint.
  The helper's memory is excluded.
- **CPU:** change in cumulative process CPU time divided by elapsed wall time.
  100% means one fully occupied CPU core. A short sample is not a battery-life
  benchmark or a guarantee about peak CPU usage.

The benchmark does not change power settings, authenticate, install anything,
or automate the UI. It reads only the app bundle and the selected process.

## Reproduce

Build the release app, then quit and reopen it. Allow startup to settle, dismiss
any dialogs, and leave the app without interaction during sampling. Find its PID
with `pgrep -x Macsomnia`, then run:

```sh
python3 scripts/measure-footprint.py --pid <PID> --seconds 30 --output .build/footprint.json
```

The script refuses a process whose executable path differs from the selected app
or whose start time predates a rebuild. Read the measurement scope and environment
alongside the numbers. Compare repeated samples under the same conditions before
drawing performance conclusions.
