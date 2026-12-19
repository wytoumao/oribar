#!/usr/bin/env python3
"""Red -> Green bug-catalog replay verifier.

Reads `docs/bugs/BUG_CATALOG.yaml`, replays EVERY cataloged bug with a real
`buggy_commit` in an isolated temporary `git worktree`, runs CURRENT HEAD's
black-box test command against that historical commit to prove it catches the
bug (non-zero exit matching `expected_failure_pattern`), and verifies ALL tests
pass (Green) on CURRENT HEAD. Writes `.verify-bugs.passed` on success.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = REPO_ROOT / "docs" / "bugs" / "BUG_CATALOG.yaml"
STAMP_PATH = REPO_ROOT / ".verify-bugs.passed"


def _strip_yaml_comment(line: str) -> str:
    in_s = False
    in_d = False
    for idx, ch in enumerate(line):
        if ch == "'" and not in_d:
            in_s = not in_s
        elif ch == '"' and not in_s:
            in_d = not in_d
        elif ch == "#" and not in_s and not in_d:
            if idx == 0 or line[idx - 1].isspace():
                return line[:idx]
    return line


def _parse_yaml_scalar(raw: str) -> Any:
    s = raw.strip()
    if s in ("null", "~", ""):
        return None
    if s == "true":
        return True
    if s == "false":
        return False
    if (s.startswith('"') and s.endswith('"')) or (s.startswith("'") and s.endswith("'")):
        if s.startswith('"'):
            try:
                return json.loads(s)
            except Exception:
                return s[1:-1]
        return s[1:-1]
    if re.fullmatch(r"-?\d+", s):
        return int(s)
    return s


def _fallback_parse_yaml(text: str) -> dict[str, Any]:
    """Zero-dependency subset parser for BUG_CATALOG.yaml when PyYAML is absent."""
    lines: list[tuple[int, str]] = []
    for raw_line in text.splitlines():
        cleaned = _strip_yaml_comment(raw_line).rstrip()
        if not cleaned.strip():
            continue
        indent = len(cleaned) - len(cleaned.lstrip(" "))
        lines.append((indent, cleaned.strip()))

    def parse_block(idx: int, min_indent: int) -> tuple[Any, int]:
        if idx >= len(lines):
            return {}, idx
        indent0, txt0 = lines[idx]
        if txt0.startswith("- "):
            arr: list[Any] = []
            while idx < len(lines) and lines[idx][0] == indent0 and lines[idx][1].startswith("- "):
                item_txt = lines[idx][1][2:].strip()
                if ":" in item_txt and not item_txt.startswith(('"', "'")):
                    key, _, rest = item_txt.partition(":")
                    obj: dict[str, Any] = {key.strip(): _parse_yaml_scalar(rest) if rest.strip() else None}
                    idx += 1
                    if rest.strip() == "" and idx < len(lines) and lines[idx][0] > indent0 + 2:
                        nested, idx = parse_block(idx, indent0 + 2)
                        obj[key.strip()] = nested
                    while idx < len(lines) and lines[idx][0] > indent0:
                        k_indent, k_txt = lines[idx]
                        if k_txt.startswith("- "):
                            break
                        k2, _, r2 = k_txt.partition(":")
                        if r2.strip():
                            obj[k2.strip()] = _parse_yaml_scalar(r2)
                            idx += 1
                        else:
                            idx += 1
                            if idx < len(lines) and lines[idx][0] > k_indent:
                                nested2, idx = parse_block(idx, k_indent + 1)
                                obj[k2.strip()] = nested2
                            else:
                                obj[k2.strip()] = None
                    arr.append(obj)
                else:
                    arr.append(_parse_yaml_scalar(item_txt))
                    idx += 1
            return arr, idx

        mapping: dict[str, Any] = {}
        while idx < len(lines) and lines[idx][0] >= min_indent:
            cur_indent, cur_txt = lines[idx]
            if cur_indent > min_indent or cur_txt.startswith("- "):
                break
            key, _, rest = cur_txt.partition(":")
            key = key.strip()
            if rest.strip():
                mapping[key] = _parse_yaml_scalar(rest)
                idx += 1
            else:
                idx += 1
                if idx < len(lines) and lines[idx][0] > cur_indent:
                    nested, idx = parse_block(idx, lines[idx][0])
                    mapping[key] = nested
                else:
                    mapping[key] = None
        return mapping, idx

    data, _ = parse_block(0, 0)
    if not isinstance(data, dict):
        raise ValueError("BUG_CATALOG.yaml root must be a mapping")
    return data


def load_catalog(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    try:
        import yaml  # type: ignore

        data = yaml.safe_load(text)
    except ImportError:
        data = _fallback_parse_yaml(text)
    if not isinstance(data, dict) or not isinstance(data.get("bugs"), list):
        raise ValueError(f"Invalid catalog format in {path}")
    return data


def compute_test_tree_hash(globs: list[str]) -> str:
    h = hashlib.sha256()
    watch_paths: list[Path] = []
    seen: set[Path] = set()

    def add_path(p: Path) -> None:
        rp = p.resolve()
        if rp in seen or not rp.is_file():
            return
        if any(part in {"__pycache__", ".pytest_cache", ".ruff_cache", ".build", "node_modules", ".venv"} for part in rp.parts):
            return
        seen.add(rp)
        watch_paths.append(rp)

    add_path(CATALOG_PATH)
    for pattern in globs:
        clean = pattern.rstrip("/")
        candidate = REPO_ROOT / clean
        if candidate.is_dir():
            for child in sorted(candidate.rglob("*")):
                add_path(child)
        elif candidate.is_file():
            add_path(candidate)
        else:
            for child in sorted(REPO_ROOT.glob(pattern)):
                if child.is_dir():
                    for sub in sorted(child.rglob("*")):
                        add_path(sub)
                else:
                    add_path(child)

    for p in sorted(watch_paths):
        rel = p.relative_to(REPO_ROOT).as_posix()
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(p.read_bytes())
        h.update(b"\0")
    return h.hexdigest()


_CLT_FW = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
_CLT_USRLIB = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
_IS_CLT_ONLY: bool | None = None


def _needs_clt_testing_flags() -> bool:
    global _IS_CLT_ONLY
    if _IS_CLT_ONLY is None:
        dev_dir = os.environ.get("DEVELOPER_DIR")
        if not dev_dir:
            try:
                dev_dir = subprocess.check_output(["xcode-select", "-p"], text=True).strip()
            except Exception:
                dev_dir = ""
        _IS_CLT_ONLY = (
            dev_dir == "/Library/Developer/CommandLineTools"
            and os.path.isdir(os.path.join(_CLT_FW, "Testing.framework"))
        )
    return _IS_CLT_ONLY


def _inject_clt_swift_test_flags(cmd: str) -> str:
    if not _needs_clt_testing_flags() or "swift test " not in cmd or "-Xswiftc" in cmd:
        return cmd
    flags = (
        f"-Xswiftc -F -Xswiftc {_CLT_FW} "
        f"-Xlinker -F -Xlinker {_CLT_FW} "
        f"-Xlinker -rpath -Xlinker {_CLT_FW} "
        f"-Xlinker -rpath -Xlinker {_CLT_USRLIB}"
    )
    return cmd.replace("swift test ", f"swift test {flags} ", 1)


def run_shell(cmd: str, cwd: Path, env: dict[str, str], timeout: int = 600) -> tuple[int, str, float]:
    cmd = _inject_clt_swift_test_flags(cmd)
    t0 = time.monotonic()
    res = subprocess.run(
        ["bash", "-lc", cmd],
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    elapsed = time.monotonic() - t0
    out = (res.stdout or "") + ("\n" + res.stderr if res.stderr else "")
    return res.returncode, out.strip(), elapsed


def build_target_env(worktree: Path, project_name: str, is_replay: bool) -> dict[str, str]:
    env = os.environ.copy()
    env["TARGET_WORKTREE_DIR"] = str(worktree)
    env["ORIBAR_TARGET_DIR"] = str(worktree)
    return env


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify tests catch real historical bugs (Red -> Green).")
    parser.add_argument("--bug", help="Replay/verify only this Bug ID (does not write full-suite stamp).")
    parser.add_argument("--list", action="store_true", help="List all bugs in catalog and exit.")
    parser.add_argument("--check-stamp", action="store_true", help="Check .verify-bugs.passed matches current test/guard files.")
    args = parser.parse_args()

    if not CATALOG_PATH.is_file():
        print(f"ERROR: Missing {CATALOG_PATH}", file=sys.stderr)
        return 1

    catalog = load_catalog(CATALOG_PATH)
    project = str(catalog.get("project") or REPO_ROOT.name)
    bugs: list[dict[str, Any]] = catalog["bugs"]

    if args.check_stamp:
        if not STAMP_PATH.is_file():
            print(f"MISSING_STAMP: {STAMP_PATH} not found. Run: python3 scripts/verify_test_catches_bugs.py", file=sys.stderr)
            return 1
        try:
            stamp = json.loads(STAMP_PATH.read_text(encoding="utf-8"))
        except Exception as exc:
            print(f"INVALID_STAMP: {exc}", file=sys.stderr)
            return 1
        expected_hash = compute_test_tree_hash(list(catalog.get("test_watch_globs") or []))
        if stamp.get("test_tree_hash") != expected_hash:
            print("STALE_STAMP: Test/guard files changed since last bug-replay run. Re-run: python3 scripts/verify_test_catches_bugs.py", file=sys.stderr)
            return 1
        print(f"STAMP_OK: verified_replay={len(stamp.get('verified_replay_bugs', []))} baseline={len(stamp.get('verified_baseline_bugs', []))}")
        return 0

    if args.list:
        for b in bugs:
            print(f"{b['id']:8s} | buggy={str(b.get('buggy_commit') or 'null'):10s} | {b.get('title')}")
        return 0

    selected = [b for b in bugs if not args.bug or b.get("id") == args.bug]
    if not selected:
        print(f"ERROR: Bug ID {args.bug!r} not found in {CATALOG_PATH}", file=sys.stderr)
        return 1

    total_t0 = time.monotonic()
    replay_bugs = [b for b in selected if b.get("buggy_commit")]
    baseline_bugs = [b for b in selected if not b.get("buggy_commit")]

    results: list[dict[str, Any]] = []
    head_cmds: list[tuple[str, str]] = []

    # 1. Replay EVERY bug with a real buggy_commit in isolated temp git worktrees
    worktree_cache: dict[str, tuple[Path, dict[str, str], float]] = {}
    temp_root = Path(tempfile.mkdtemp(prefix=f"{project}-bug-replay-"))
    try:
        for bug in replay_bugs:
            bug_id = str(bug["id"])
            sha = str(bug["buggy_commit"])
            build_cmd = str(bug.get("build_cmd") or "").strip()
            test_cmd = str(bug.get("test_cmd") or "").strip()
            pattern = str(bug.get("expected_failure_pattern") or "").strip()
            if not test_cmd or not pattern:
                print(f"ERROR: {bug_id} with buggy_commit={sha} missing test_cmd or expected_failure_pattern", file=sys.stderr)
                return 1

            if sha not in worktree_cache:
                wt_dir = temp_root / f"wt-{sha[:8]}"
                print(f"==> [Replay Setup] Checking out {sha} in temp worktree {wt_dir}...", flush=True)
                add_res = subprocess.run(
                    ["git", "worktree", "add", "--detach", str(wt_dir), sha],
                    cwd=str(REPO_ROOT),
                    capture_output=True,
                    text=True,
                )
                if add_res.returncode != 0:
                    print(f"ERROR: git worktree add failed for {sha}:\n{add_res.stderr}", file=sys.stderr)
                    return 1
                wt_env = build_target_env(wt_dir, project, is_replay=True)
                build_sec = 0.0
                if build_cmd:
                    print(f"==> [Replay Build] {sha}: {build_cmd}", flush=True)
                    rc, bout, build_sec = run_shell(build_cmd, cwd=wt_dir, env=wt_env, timeout=600)
                    if rc != 0:
                        print(f"ERROR: build_cmd failed on buggy_commit {sha}:\n{bout}", file=sys.stderr)
                        return 1
                worktree_cache[sha] = (wt_dir, wt_env, build_sec)

            wt_dir, wt_env, _ = worktree_cache[sha]
            print(f"==> [Red Check] Running HEAD test against {bug_id} ({sha}): {test_cmd}", flush=True)
            rc, out, elapsed = run_shell(test_cmd, cwd=REPO_ROOT, env=wt_env, timeout=300)
            if rc == 0:
                print(
                    f"FAIL [{bug_id}]: Test PASSED GREEN on buggy_commit {sha} instead of catching the bug!\n"
                    f"Command: {test_cmd}\nOutput:\n{out}",
                    file=sys.stderr,
                )
                return 1
            if not re.search(pattern, out, re.MULTILINE):
                print(
                    f"FAIL [{bug_id}]: Test failed on {sha} (exit={rc}), but output did NOT match expected_failure_pattern /{pattern}/!\n"
                    f"Output:\n{out}",
                    file=sys.stderr,
                )
                return 1

            print(f"    OK [{bug_id}] Caught Red on {sha} in {elapsed:.1f}s (matched /{pattern}/)", flush=True)
            results.append({"id": bug_id, "commit": sha, "red": "CAUGHT", "elapsed": elapsed})
            head_cmds.append((bug_id, test_cmd))
    finally:
        for wt_dir, _, _ in worktree_cache.values():
            subprocess.run(["git", "worktree", "remove", "--force", str(wt_dir)], cwd=str(REPO_ROOT), capture_output=True)
        subprocess.run(["git", "worktree", "prune"], cwd=str(REPO_ROOT), capture_output=True)
        shutil.rmtree(temp_root, ignore_errors=True)

    # 2. Verify HEAD passes GREEN for every replayed bug command AND every baseline bug command
    head_env = build_target_env(REPO_ROOT, project, is_replay=False)
    # Deduplicate identical HEAD commands while reporting per bug
    cmd_cache: dict[str, tuple[int, str, float]] = {}
    for bug_id, cmd in head_cmds:
        if cmd not in cmd_cache:
            print(f"==> [Green Check] Verifying {bug_id} on HEAD: {cmd}", flush=True)
            cmd_cache[cmd] = run_shell(cmd, cwd=REPO_ROOT, env=head_env, timeout=300)
        rc, out, elapsed = cmd_cache[cmd]
        if rc != 0:
            print(f"FAIL [{bug_id}]: Regression check FAILED on HEAD!\nOutput:\n{out}", file=sys.stderr)
            return 1
        for r in results:
            if r["id"] == bug_id:
                r["green"] = "PASS"
                r["head_elapsed"] = elapsed

    for bug in baseline_bugs:
        bug_id = str(bug["id"])
        cmd = str(bug.get("baseline_test_cmd") or bug.get("test_cmd") or "").strip()
        if not cmd:
            continue
        if cmd not in cmd_cache:
            print(f"==> [Baseline Check] Verifying {bug_id} on HEAD: {cmd}", flush=True)
            cmd_cache[cmd] = run_shell(cmd, cwd=REPO_ROOT, env=head_env, timeout=300)
        rc, out, elapsed = cmd_cache[cmd]
        if rc != 0:
            print(f"FAIL [{bug_id}]: Baseline check FAILED on HEAD!\nCommand: {cmd}\nOutput:\n{out}", file=sys.stderr)
            return 1
        results.append({"id": bug_id, "commit": "pre-repo", "red": "N/A(baseline)", "green": "PASS", "elapsed": elapsed})

    total_sec = time.monotonic() - total_t0
    head_sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=str(REPO_ROOT), text=True).strip()
    globs = list(catalog.get("test_watch_globs") or [])
    tree_hash = compute_test_tree_hash(globs)

    print("\n=== Bug Catalog Verification Summary ===")
    print(f"{'ID':8s} | {'Buggy Commit':12s} | {'Buggy State':13s} | {'HEAD State':10s} | {'Time(s)':7s}")
    print("-" * 62)
    for r in results:
        print(f"{r['id']:8s} | {r['commit'][:12]:12s} | {r['red']:13s} | {r.get('green', 'PASS'):10s} | {r['elapsed']:7.2f}")
    print(f"Total elapsed: {total_sec:.2f}s | API cost: $0.000000 (offline deterministic replay)")

    if not args.bug:
        stamp = {
            "project": project,
            "head": head_sha,
            "test_tree_hash": tree_hash,
            "verified_replay_bugs": [b["id"] for b in replay_bugs],
            "verified_baseline_bugs": [b["id"] for b in baseline_bugs],
            "elapsed_sec": round(total_sec, 2),
            "api_cost_usd": 0.0,
            "timestamp": datetime.now(timezone.utc).isoformat(),
        }
        STAMP_PATH.write_text(json.dumps(stamp, indent=2) + "\n", encoding="utf-8")
        print(f"Wrote verification stamp: {STAMP_PATH}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
