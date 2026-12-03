#!/usr/bin/env python3
"""Read-only macOS app-size and running-process measurements (Python 3)."""

import argparse
import datetime
import hashlib
import json
import platform
import plistlib
import statistics
import subprocess
import time
from pathlib import Path


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def cpu_seconds(value):
    days, _, clock = value.rpartition('-')
    parts = [float(part) for part in clock.split(':')]
    seconds = sum(part * 60 ** index for index, part in enumerate(reversed(parts)))
    return seconds + (int(days) * 86400 if days else 0)


def sample(pid):
    line = command('/bin/ps', '-p', str(pid), '-o', 'rss=', '-o', 'time=')
    rss, cpu = line.split()
    return {'rss_bytes': int(rss) * 1024, 'cpu_seconds': cpu_seconds(cpu)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path('dist/Macsomnia.app'))
    parser.add_argument('--pid', type=int, required=True)
    parser.add_argument('--seconds', type=int, default=30)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.seconds < 10:
        parser.error('--seconds must be at least 10')
    app = args.app.resolve()
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    executable = app / 'Contents/MacOS' / info['CFBundleExecutable']
    running_path = command('/bin/ps', '-p', str(args.pid), '-o', 'comm=')
    if Path(running_path).resolve() != executable:
        parser.error('The process executable does not match --app. Reopen that app first.')
    launch_time = datetime.datetime.strptime(
        command('/bin/ps', '-p', str(args.pid), '-o', 'lstart='), '%a %b %d %H:%M:%S %Y'
    ).timestamp()
    if executable.stat().st_mtime > launch_time + 1:
        parser.error('The app was rebuilt after this process started. Quit and reopen it first.')
    files = [path for path in app.rglob('*') if path.is_file()]
    started = time.monotonic()
    samples = [sample(args.pid)]
    for index in range(1, args.seconds + 1):
        time.sleep(max(0, started + index - time.monotonic()))
        samples.append(sample(args.pid))
    elapsed = time.monotonic() - started
    resident = [item['rss_bytes'] for item in samples]
    report = {
        'recorded_at_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'app_version': info['CFBundleShortVersionString'],
        'architecture': platform.machine(),
        'macos_version': platform.mac_ver()[0],
        'processor': command('/usr/sbin/sysctl', '-n', 'machdep.cpu.brand_string'),
        'app_logical_bytes': sum(path.stat().st_size for path in files),
        'app_allocated_bytes': sum(path.stat().st_blocks * 512 for path in files),
        'app_executable_sha256': hashlib.sha256(executable.read_bytes()).hexdigest(),
        'duration_seconds': round(elapsed, 3),
        'samples': len(samples),
        'app_rss_bytes': {
            'median': statistics.median(resident),
            'minimum': min(resident),
            'maximum': max(resident),
        },
        'app_cpu_percent_one_core': round(
            (samples[-1]['cpu_seconds'] - samples[0]['cpu_seconds']) / elapsed * 100, 3
        ),
        'scope': 'App process only; RSS includes shared pages. Helper memory is not included.',
        'method': 'One ps RSS sample per second; CPU is cumulative process CPU time delta / elapsed wall time.',
        'limitations': 'Single-machine observation, not a cross-device benchmark or peak-memory bound. Relaunch after rebuilding before measurement.',
    }
    content = json.dumps(report, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(content)
    print(content, end='')


if __name__ == '__main__':
    main()
