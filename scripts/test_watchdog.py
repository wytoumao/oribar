#!/usr/bin/env python3
"""Runs a test command, streaming its output, and fails loudly when it goes silent.

Usage: test_watchdog.py --log <file> [--idle-timeout <seconds>] -- <command...>

While the command keeps printing this is equivalent to `command 2>&1 | tee <file>` and exits with the command's
status. After <idle-timeout> seconds without any output (default 240, env ORIBAR_TEST_IDLE_TIMEOUT) it samples the
test process, kills the process tree, keeps a copy of the log and exits 124, naming the last test that started.
"""
from __future__ import annotations

import argparse
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

STARTED_RE = re.compile(r"◇ Test (?!run )(.+?) started\.")
FINISHED_RE = re.compile(r"[✔✘] Test (?!run )(.+?) (?:passed|failed) after")


def descendants(root: int) -> list[tuple[int, str]]:
    out = subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True).stdout
    children: dict[int, list[tuple[int, str]]] = {}
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) >= 2:
            children.setdefault(int(parts[1]), []).append((int(parts[0]), parts[2] if len(parts) > 2 else ""))
    found: list[tuple[int, str]] = []
    queue = [root]
    while queue:
        for pid, command in children.get(queue.pop(0), []):
            found.append((pid, command))
            queue.append(pid)
    return found


def sample_process(pid: int) -> str:
    with tempfile.NamedTemporaryFile(suffix=".sample.txt", delete=False) as handle:
        path = handle.name
    try:
        subprocess.run(["sample", str(pid), "3", "-file", path], capture_output=True, timeout=60)
        with open(path, encoding="utf-8", errors="replace") as report:
            return report.read() or "(sample produced no output)"
    except (OSError, subprocess.SubprocessError) as error:
        return f"(sample failed: {error})"
    finally:
        os.unlink(path)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--log", required=True)
    parser.add_argument("--idle-timeout", type=float,
                        default=float(os.environ.get("ORIBAR_TEST_IDLE_TIMEOUT") or 240))
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("missing command")

    child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    assert child.stdout is not None
    fd = child.stdout.fileno()
    captured = bytearray()

    with open(args.log, "wb") as log:
        def emit(chunk: bytes) -> None:
            captured.extend(chunk)
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            log.write(chunk)
            log.flush()

        while True:
            if select.select([fd], [], [], args.idle_timeout)[0]:
                chunk = os.read(fd, 65536)
                if not chunk:
                    status = child.wait()
                    return status if status >= 0 else 128 - status
                emit(chunk)
                continue

            # Silent for too long: collect evidence first, then kill.
            tree = descendants(child.pid)
            targets = [(pid, cmd) for pid, cmd in tree
                       if re.search(r"swiftpm-testing-helper|xctest|PackageTests", cmd)] or tree[-1:] or [(child.pid, "")]
            text = captured.decode("utf-8", "replace")
            started = STARTED_RE.findall(text)
            unfinished = [name for name in started if name not in set(FINISHED_RE.findall(text))]
            for pid, cmd in targets[-2:]:
                log.write(f"\n===== sample of hung pid {pid}: {cmd} =====\n".encode())
                log.write(sample_process(pid).encode())
            for pid, _ in reversed(tree):
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            child.kill()
            child.wait()

            summary = (
                f"FAIL: no test output for {args.idle_timeout:.0f}s; killed the test run. "
                f"Last test that started: {started[-1] if started else '(none: hung before any test started)'}."
                f"{' Unfinished (oldest first): ' + ', '.join(unfinished) if unfinished else ''}"
            )
            log.write(f"\n{summary}\n".encode())
            log.flush()
            keep = os.path.join(tempfile.gettempdir(), f"oribar_test_hang_{time.strftime('%Y%m%d_%H%M%S')}.log")
            shutil.copyfile(args.log, keep)
            sys.stdout.flush()
            print(f"\n{summary}\nFull output and process sample: {keep}", file=sys.stderr, flush=True)
            return 124


if __name__ == "__main__":
    raise SystemExit(main())
