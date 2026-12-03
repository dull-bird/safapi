#!/usr/bin/env python3
"""Bounded, read-only macOS process-tree sampling. No command arguments/page contents recorded."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time


def cpu_seconds(raw):
    days, _, value = raw.rpartition('-')
    parts = [float(x) for x in value.split(':')]
    total = 0
    for part in parts:
        total = total * 60 + part
    return total + (int(days) * 86400 if days else 0)


def processes():
    result = subprocess.run(['/bin/ps', '-axo', 'pid=,ppid=,rss=,time=,comm='], check=True, capture_output=True, text=True, timeout=5)
    rows = {}
    for line in result.stdout.splitlines():
        values = line.strip().split(None, 4)
        if len(values) == 5:
            pid, parent, rss, cpu, command = values
            rows[int(pid)] = {'parent': int(parent), 'rssMiB': int(rss) / 1024, 'cpuSeconds': cpu_seconds(cpu), 'name': Path(command).name}
    return rows


def descendants(rows, root):
    ids = {root} if root in rows else set()
    for _ in range(32):
        added = {pid for pid, row in rows.items() if row['parent'] in ids} - ids
        if not added:
            break
        ids |= added
    return ids


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--pid', type=int, help='SafaPi PID; otherwise find the single running SafaPi')
    p.add_argument('--duration', type=float, default=60)
    p.add_argument('--interval', type=float, default=2)
    p.add_argument('--output', type=Path, help='New private JSON report file (no overwrite)')
    p.add_argument('--max-average-cpu', type=float, default=50)
    p.add_argument('--max-tree-rss-mib', type=float, default=1536)
    args = p.parse_args()
    if not 2 <= args.duration <= 600 or not 1 <= args.interval <= 30 or args.interval > args.duration:
        p.error('duration must be 2–600s, interval 1–30s and <= duration')
    rows = processes()
    candidates = [pid for pid, row in rows.items() if row['name'] == 'SafaPi']
    pid = args.pid
    if pid is None:
        if len(candidates) != 1:
            p.error('expected one SafaPi; specify --pid')
        pid = candidates[0]
    if pid not in rows or rows[pid]['name'] != 'SafaPi':
        p.error('target is not a live SafaPi process')
    report = {'rootPID': pid, 'scope': 'live SafaPi process tree only; excludes Safari and exited short-lived workers',
              'cpuDefinition': '100% = one core; RSS includes shared pages, not physical footprint', 'samples': []}
    start = time.monotonic()
    previous, previous_time = rows, start
    deadline = start + args.duration
    while time.monotonic() < deadline:
        time.sleep(min(args.interval, max(0, deadline - time.monotonic())))
        now = time.monotonic()
        rows = processes()
        if pid not in rows or rows[pid]['name'] != 'SafaPi':
            raise SystemExit('SafaPi exited/replaced; measurement incomplete')
        ids = descendants(rows, pid)
        # Discard negative/reused PID deltas; new workers contribute their lifetime CPU.
        cpu = sum(max(0, rows[i]['cpuSeconds'] - previous.get(i, {}).get('cpuSeconds', 0)) for i in ids) / (now - previous_time) * 100
        report['samples'].append({'elapsedSeconds': round(now - start, 2), 'intervalSeconds': now - previous_time, 'treeCPUPercent': round(cpu, 2),
                                  'treeRSSMiB': round(sum(rows[i]['rssMiB'] for i in ids), 2), 'liveProcesses': len(ids)})
        previous, previous_time = rows, now
    samples = report['samples']
    report['averageCPUPercent'] = round(sum(s['treeCPUPercent'] * s['intervalSeconds'] for s in samples) / sum(s['intervalSeconds'] for s in samples), 2)
    report['peakCPUPercent'] = max(s['treeCPUPercent'] for s in samples)
    report['peakTreeRSSMiB'] = max(s['treeRSSMiB'] for s in samples)
    report['withinConfiguredBudget'] = report['averageCPUPercent'] <= args.max_average_cpu and report['peakTreeRSSMiB'] <= args.max_tree_rss_mib
    data = json.dumps(report, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, 'w') as f:
            f.write(data)
    print(data, end='')
    return 0 if report['withinConfiguredBudget'] else 2


if __name__ == '__main__':
    raise SystemExit(main())
