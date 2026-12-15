#!/usr/bin/env python3
"""Persistent QA report + screenshot proof generator and .live-e2e.passed stamp manager."""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

PROJECT_NAME = "oribar"
RUNTIME_WATCH_GLOBS = [
    "Sources/",
    "Package.swift",
    "scripts/run_live_e2e.sh",
    "scripts/verify_all.sh",
    "scripts/qa_report.py",
]
MIN_SCREENSHOTS = 3

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
SKIP_DIR_PARTS = {
    "target",
    ".build",
    "build",
    "node_modules",
    ".venv",
    "__pycache__",
    ".git",
    "qa-reports",
    "qa_reports",
    ".pytest_cache",
    ".ruff_cache",
    "screenshots",
    "demo",
    "test-artifacts",
}


def default_repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def _run_git(repo_root: Path, args: list[str]) -> str:
    try:
        res = subprocess.run(
            ["git", *args],
            cwd=str(repo_root),
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if res.returncode == 0:
            return res.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""
    return ""


def collect_git_info(repo_root: Path) -> dict[str, Any]:
    branch = _run_git(repo_root, ["rev-parse", "--abbrev-ref", "HEAD"]) or "unknown"
    head_sha = _run_git(repo_root, ["rev-parse", "HEAD"]) or "unknown"
    short_sha = _run_git(repo_root, ["rev-parse", "--short", "HEAD"]) or "nogit"
    status_raw = _run_git(repo_root, ["status", "--short"])
    dirty_files = [line for line in status_raw.splitlines() if line.strip()]
    return {
        "branch": branch,
        "head_sha": head_sha,
        "short_sha": short_sha,
        "dirty_files": dirty_files,
    }


def read_bug_stamp(repo_root: Path) -> dict[str, Any] | None:
    p = repo_root / ".verify-bugs.passed"
    if not p.is_file():
        return None
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def verify_png(path: Path) -> tuple[bool, int, str]:
    if not path.is_file():
        return False, 0, "file missing"
    size = path.stat().st_size
    if size <= 1024:
        return False, size, f"file too small ({size} bytes)"
    with path.open("rb") as fh:
        magic = fh.read(len(PNG_MAGIC))
    if magic != PNG_MAGIC:
        return False, size, "invalid PNG header"
    return True, size, "ok"


def compute_runtime_tree_hash(
    repo_root: Path | None = None,
    watch_globs: list[str] | None = None,
) -> str:
    root = (repo_root or default_repo_root()).resolve()
    globs = watch_globs if watch_globs is not None else RUNTIME_WATCH_GLOBS
    h = hashlib.sha256()
    seen: set[Path] = set()
    files: list[Path] = []

    def add_path(p: Path) -> None:
        rp = p.resolve()
        if rp in seen or not rp.is_file() or rp.name == ".DS_Store":
            return
        try:
            rel_parts = rp.relative_to(root).parts
        except ValueError:
            return
        if any(part in SKIP_DIR_PARTS for part in rel_parts):
            return
        seen.add(rp)
        files.append(rp)

    for pattern in globs:
        clean = pattern.rstrip("/")
        candidate = root / clean
        if candidate.is_dir():
            for child in sorted(candidate.rglob("*")):
                add_path(child)
        elif candidate.is_file():
            add_path(candidate)
        else:
            for child in sorted(root.glob(pattern)):
                if child.is_dir():
                    for sub in sorted(child.rglob("*")):
                        add_path(sub)
                else:
                    add_path(child)

    for p in sorted(files):
        rel = p.relative_to(root).as_posix()
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(p.read_bytes())
        h.update(b"\0")
    return h.hexdigest()


def init_run_dir(repo_root: Path | None = None, kind: str = "live-e2e") -> tuple[Path, Path]:
    root = (repo_root or default_repo_root()).resolve()
    reports_root = root / "qa-reports"
    reports_root.mkdir(parents=True, exist_ok=True)
    short_sha = _run_git(root, ["rev-parse", "--short", "HEAD"]) or "nogit"
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    base_name = f"{ts}_{short_sha}_{kind}"
    run_dir = reports_root / base_name
    suffix = 1
    while run_dir.exists():
        suffix += 1
        run_dir = reports_root / f"{base_name}_{suffix}"
    shots_dir = run_dir / "screenshots"
    shots_dir.mkdir(parents=True, exist_ok=True)
    return run_dir, shots_dir


def _status_badge(status: str) -> str:
    s = status.upper()
    if s == "PASS":
        return "✅ PASS"
    if s == "BLOCKED":
        return "⚠️ BLOCKED"
    if s == "PARTIAL":
        return "🟡 PARTIAL"
    return "❌ FAIL"


def _fmt_kb(size_bytes: int) -> str:
    return f"{size_bytes / 1024.0:.1f} KB"


def _perf_badge(verdict: str) -> str:
    v = verdict.upper()
    if v == "OK":
        return "✅ OK"
    if v == "WARN":
        return "⚠️ WARN"
    return "🔴 ANOMALY"


def _render_markdown(
    meta: dict[str, Any],
    *,
    img_prefix: str,
) -> str:
    lines: list[str] = []
    lines.append(f"# QA 实测报告 — `{meta['project']}` ({meta['kind']})")
    lines.append("")
    lines.append(f"- **结果状态**: {_status_badge(meta['status'])}")
    lines.append(f"- **执行时间**: {meta['generated_at_local']} (`{meta['generated_at_utc']}`)")
    lines.append(f"- **Git 分支 / Commit**: `{meta['branch']}` @ `{meta['short_sha']}` (`{meta['head_sha']}`)")
    lines.append(f"- **总耗时**: `{meta['elapsed_sec']:.2f}s`")
    lines.append(f"- **真实 API 成本**: `${meta['total_cost_usd']:.6f} USD`")
    lines.append(f"- **截图凭证数量**: `{meta['valid_screenshot_count']}` 张有效 PNG")
    if meta.get("runtime_tree_hash"):
        lines.append(f"- **运行时源码哈希**: `{meta['runtime_tree_hash'][:16]}...`")
    lines.append("")

    if meta.get("error_summary"):
        lines.append("## 失败 / 异常摘要")
        lines.append("")
        lines.append("```text")
        lines.append(str(meta["error_summary"]).strip())
        lines.append("```")
        lines.append("")

    if meta.get("blocked_reasons"):
        lines.append("## BLOCKED（缺少前置条件，未伪造通过）")
        lines.append("")
        for item in meta["blocked_reasons"]:
            lines.append(f"- {item}")
        lines.append("")

    if meta.get("notes"):
        lines.append("## 测试环境与隔离说明")
        lines.append("")
        for n in meta["notes"]:
            lines.append(f"- {n}")
        lines.append("")

    lines.append("## 分步执行明细（完全模拟真人操作）")
    lines.append("")
    lines.append("| # | 测试步骤 | 状态 | 耗时(s) | 验证说明 | 对应截图 |")
    lines.append("| --- | --- | --- | --- | --- | --- |")
    for idx, st in enumerate(meta.get("steps") or [], start=1):
        shot_name = Path(st["screenshot"]).name if st.get("screenshot") else ""
        shot_cell = f"`{shot_name}`" if shot_name else "—"
        detail = str(st.get("detail") or "").replace("|", "\\|").replace("\n", " ")
        name = str(st.get("name") or f"Step {idx}").replace("|", "\\|")
        lines.append(
            f"| {idx} | {name} | {_status_badge(str(st.get('status') or 'FAIL'))} | "
            f"{float(st.get('elapsed_sec') or 0.0):.2f} | {detail} | {shot_cell} |"
        )
    lines.append("")

    shots = meta.get("screenshots") or []
    lines.append("## 实测过程截图凭证")
    lines.append("")
    if not shots:
        lines.append("_本次未产出截图（详见上方状态或 BLOCKED 说明）。_")
        lines.append("")
    else:
        for idx, sh in enumerate(shots, start=1):
            fname = sh["file"]
            caption = sh.get("caption") or fname
            size_txt = _fmt_kb(int(sh.get("size_bytes") or 0))
            state_txt = "有效 PNG" if sh.get("valid") else f"无效: {sh.get('reason')}"
            lines.append(f"### {idx}. {caption} (`{fname}`, {size_txt}, {state_txt})")
            lines.append("")
            lines.append(f"![{caption}]({img_prefix}{fname})")
            lines.append("")

    cost_rows = meta.get("cost_rows") or []
    if cost_rows:
        lines.append("## 真实 API 调用与成本明细 (`voice_api_usage`)")
        lines.append("")
        lines.append("| Call Type | Provider | Model | In/Out Tokens | Cost (USD) |")
        lines.append("| --- | --- | --- | --- | --- |")
        for r in cost_rows:
            tok = f"{r.get('prompt_tokens', 0)}/{r.get('output_tokens', 0)}"
            lines.append(
                f"| `{r.get('call_type', '')}` | `{r.get('provider', '')}` | "
                f"`{r.get('model', '')}` | {tok} | `${float(r.get('cost_usd') or 0.0):.6f}` |"
            )
        lines.append("")

    perf = meta.get("perf_summary")
    if isinstance(perf, dict):
        asset_prefix = img_prefix.replace("screenshots/", "")
        b = perf.get("baseline") or {}
        c = perf.get("cooldown") or {}
        adv = str(perf.get("advisory_status") or "OK").upper()
        lines.append("## 性能遥测与异常体检（仅观测，不阻断功能门禁）")
        lines.append("")
        lines.append(f"- **性能观测结论**: `{_perf_badge(adv)}`（采样点数 `{perf.get('sample_count', 0)}`，跨度 `{float(perf.get('duration_sec') or 0.0):.2f}s`）")
        lines.append(
            f"- **基线 vs 冷却**: 空闲基线 CPU `{b.get('avg_cpu_pct', 0):.2f}%` / 物理内存 `{b.get('phys_mb', 0):.2f} MB`（FDs `{b.get('fds', 0)}`）→ "
            f"冷却回落 CPU `{c.get('avg_cpu_pct', 0):.2f}%` / 物理内存 `{c.get('phys_mb', 0):.2f} MB`（净增 `{float(perf.get('net_mem_delta_mb') or 0.0):+.2f} MB`，FDs `{int(perf.get('net_fds_delta') or 0):+d}`）"
        )
        lines.append(
            f"- **全程峰值**: Oribar CPU `{float(perf.get('peak_proc_cpu_pct') or 0.0):.2f}%` · 系统 CPU `{float(perf.get('peak_sys_cpu_pct') or 0.0):.2f}%` · 物理内存 `{float(perf.get('peak_phys_mb') or 0.0):.2f} MB`"
        )
        if perf.get("chart_svg_file") or perf.get("samples_csv_file"):
            svg_rel = f"{asset_prefix}{perf.get('chart_svg_file', 'perf_chart.svg')}"
            csv_rel = f"{asset_prefix}{perf.get('samples_csv_file', 'perf_samples.csv')}"
            lines.append(f"- **趋势图与原始时序**: [perf_chart.svg]({svg_rel}) · [perf_samples.csv]({csv_rel})")
        lines.append("")
        lines.append("| 阶段 | Avg/Peak CPU | 系统CPU均值 | 起始→峰值→结束内存(MB) | 内存净波动 | 唤醒/s | 判定 | 说明 |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
        for ev in perf.get("events") or []:
            reasons = "；".join(ev.get("reasons") or []) or "无异常凸起"
            name = str(ev.get("name") or "").replace("|", "\\|")
            reasons_escaped = reasons.replace("|", "\\|")
            lines.append(
                f"| `{ev.get('short_label', '')}` {name} | "
                f"{float(ev.get('avg_cpu_pct') or 0):.1f}% / {float(ev.get('peak_cpu_pct') or 0):.1f}% | "
                f"{float(ev.get('sys_cpu_avg_pct') or 0):.1f}% | "
                f"{float(ev.get('start_phys_mb') or 0):.1f} → {float(ev.get('peak_phys_mb') or 0):.1f} → {float(ev.get('end_phys_mb') or 0):.1f} | "
                f"{float(ev.get('mem_spike_mb') or 0):+.2f} | "
                f"{float(ev.get('wakeups_avg_s') or 0):.1f} | "
                f"{_perf_badge(str(ev.get('verdict') or 'OK'))} | {reasons_escaped} |"
            )
        lines.append("")
        anomalies = perf.get("anomalies") or []
        if anomalies:
            lines.append("### 性能告警清单")
            lines.append("")
            for a in anomalies:
                rs = "；".join(a.get("reasons") or [])
                lines.append(f"- **{_perf_badge(str(a.get('verdict') or 'WARN'))}** `{a.get('short_label', '')}` {a.get('name', '')}: {rs}")
            lines.append("")

    bug_stamp = meta.get("bug_stamp")
    lines.append("## 历史 Bug 目录 Red->Green 状态")
    lines.append("")
    if isinstance(bug_stamp, dict):
        replayed = len(bug_stamp.get("verified_replay_bugs") or [])
        baseline = len(bug_stamp.get("verified_baseline_bugs") or [])
        lines.append(
            f"- `.verify-bugs.passed`: 已记录（回放抓红 `{replayed}` 条，建库基线 `{baseline}` 条，"
            f"验证时间 `{bug_stamp.get('verified_at', 'unknown')}`）。"
        )
    else:
        lines.append("- `.verify-bugs.passed`: 当前未找到印章（静态与 Bug 回放门禁由 `verify_test_catches_bugs.py` 维护）。")
    lines.append("")

    if meta.get("manual_verify"):
        lines.append("## `MANUAL_VERIFY`（自动化物理边界，需人工抽检）")
        lines.append("")
        for item in meta["manual_verify"]:
            lines.append(f"- {item}")
        lines.append("")

    dirty = meta.get("dirty_files") or []
    if dirty:
        lines.append("## 执行时工作区未提交改动")
        lines.append("")
        lines.append("```text")
        lines.extend(dirty[:40])
        if len(dirty) > 40:
            lines.append(f"... ({len(dirty) - 40} more)")
        lines.append("```")
        lines.append("")

    return "\n".join(lines)


def _render_html(meta: dict[str, Any], *, img_prefix: str, perf_svg_inline: str = "") -> str:
    status = str(meta["status"]).upper()
    badge_cls = {
        "PASS": "badge-pass",
        "BLOCKED": "badge-blocked",
        "PARTIAL": "badge-partial",
    }.get(status, "badge-fail")

    step_rows_html: list[str] = []
    for idx, st in enumerate(meta.get("steps") or [], start=1):
        shot_name = Path(st["screenshot"]).name if st.get("screenshot") else "—"
        st_status = str(st.get("status") or "FAIL").upper()
        st_cls = "badge-pass" if st_status == "PASS" else ("badge-blocked" if st_status == "BLOCKED" else "badge-fail")
        step_rows_html.append(
            "<tr>"
            f"<td>{idx}</td>"
            f"<td>{html.escape(str(st.get('name') or f'Step {idx}'))}</td>"
            f"<td><span class='badge {st_cls}'>{html.escape(st_status)}</span></td>"
            f"<td>{float(st.get('elapsed_sec') or 0.0):.2f}s</td>"
            f"<td>{html.escape(str(st.get('detail') or ''))}</td>"
            f"<td><code>{html.escape(shot_name)}</code></td>"
            "</tr>"
        )

    shots_html: list[str] = []
    for idx, sh in enumerate(meta.get("screenshots") or [], start=1):
        fname = html.escape(sh["file"])
        src = html.escape(f"{img_prefix}{sh['file']}")
        cap = html.escape(str(sh.get("caption") or sh["file"]))
        size_txt = html.escape(_fmt_kb(int(sh.get("size_bytes") or 0)))
        shots_html.append(
            "<figure class='shot-card'>"
            f"<figcaption><strong>#{idx} {cap}</strong> <span>({fname} · {size_txt})</span></figcaption>"
            f"<a href='{src}' target='_blank'><img src='{src}' alt='{cap}' loading='lazy'></a>"
            "</figure>"
        )
    if not shots_html:
        shots_html.append("<p class='muted'>本次未产出截图（详见上方状态或 BLOCKED 说明）。</p>")

    cost_section = ""
    cost_rows = meta.get("cost_rows") or []
    if cost_rows:
        rows_str = "".join(
            "<tr>"
            f"<td><code>{html.escape(str(r.get('call_type', '')))}</code></td>"
            f"<td><code>{html.escape(str(r.get('provider', '')))}</code></td>"
            f"<td><code>{html.escape(str(r.get('model', '')))}</code></td>"
            f"<td>{int(r.get('prompt_tokens') or 0)}/{int(r.get('output_tokens') or 0)}</td>"
            f"<td><code>${float(r.get('cost_usd') or 0.0):.6f}</code></td>"
            "</tr>"
            for r in cost_rows
        )
        cost_section = (
            "<section class='card'>"
            "<h2>真实 API 调用与成本明细</h2>"
            "<table><thead><tr><th>Call Type</th><th>Provider</th><th>Model</th><th>In/Out Tok</th><th>Cost (USD)</th></tr></thead>"
            f"<tbody>{rows_str}</tbody></table></section>"
        )

    blocked_section = ""
    if meta.get("blocked_reasons"):
        items = "".join(f"<li>{html.escape(str(x))}</li>" for x in meta["blocked_reasons"])
        blocked_section = f"<section class='card warn-box'><h2>BLOCKED（前置条件未满足）</h2><ul>{items}</ul></section>"

    error_section = ""
    if meta.get("error_summary"):
        error_section = (
            "<section class='card err-box'><h2>失败 / 异常摘要</h2>"
            f"<pre>{html.escape(str(meta['error_summary']))}</pre></section>"
        )

    notes_items = "".join(f"<li>{html.escape(str(n))}</li>" for n in (meta.get("notes") or []))
    manual_items = "".join(f"<li>{html.escape(str(m))}</li>" for m in (meta.get("manual_verify") or []))

    perf_section = ""
    perf = meta.get("perf_summary")
    if isinstance(perf, dict):
        adv = str(perf.get("advisory_status") or "OK").upper()
        adv_cls = "badge-pass" if adv == "OK" else ("badge-blocked" if adv == "WARN" else "badge-fail")
        b = perf.get("baseline") or {}
        c = perf.get("cooldown") or {}
        ev_rows_html: list[str] = []
        for ev in perf.get("events") or []:
            v = str(ev.get("verdict") or "OK").upper()
            v_cls = "badge-pass" if v == "OK" else ("badge-blocked" if v == "WARN" else "badge-fail")
            reasons_txt = "；".join(ev.get("reasons") or []) or "无异常"
            ev_rows_html.append(
                "<tr>"
                f"<td><code>{html.escape(str(ev.get('short_label', '')))}</code> {html.escape(str(ev.get('name', '')))}</td>"
                f"<td>{float(ev.get('avg_cpu_pct') or 0):.1f}% / {float(ev.get('peak_cpu_pct') or 0):.1f}%</td>"
                f"<td>{float(ev.get('sys_cpu_avg_pct') or 0):.1f}%</td>"
                f"<td>{float(ev.get('start_phys_mb') or 0):.1f} → {float(ev.get('peak_phys_mb') or 0):.1f} → {float(ev.get('end_phys_mb') or 0):.1f}</td>"
                f"<td>{float(ev.get('mem_spike_mb') or 0):+.2f} MB</td>"
                f"<td>{float(ev.get('wakeups_avg_s') or 0):.1f}/s</td>"
                f"<td><span class='badge {v_cls}'>{html.escape(v)}</span></td>"
                f"<td>{html.escape(reasons_txt)}</td>"
                "</tr>"
            )
        anom_html = ""
        anomalies = perf.get("anomalies") or []
        if anomalies:
            anom_items = "".join(
                f"<li><strong>[{html.escape(str(a.get('verdict', 'WARN')))}]</strong> "
                f"{html.escape(str(a.get('short_label', '')))} {html.escape(str(a.get('name', '')))}: "
                f"{html.escape('；'.join(a.get('reasons') or []))}</li>"
                for a in anomalies
            )
            anom_html = f"<div class='warn-box' style='padding:10px 14px;border-radius:8px;margin:10px 0;'><strong>性能告警：</strong><ul>{anom_items}</ul></div>"
        perf_section = (
            "<section class='card'>"
            f"<h2>性能遥测与异常体检 <span class='badge {adv_cls}'>{html.escape(adv)}</span> "
            "<span class='muted' style='font-size:12px;font-weight:400;'>（仅性能观测 · 与功能 E2E 门禁独立）</span></h2>"
            "<div class='meta-grid' style='margin:10px 0 14px;'>"
            f"<div class='kpi'><div class='label'>基线 CPU / 内存</div><div class='val'>{float(b.get('avg_cpu_pct') or 0):.2f}% / {float(b.get('phys_mb') or 0):.1f} MB</div></div>"
            f"<div class='kpi'><div class='label'>峰值 CPU / 内存</div><div class='val'>{float(perf.get('peak_proc_cpu_pct') or 0):.1f}% / {float(perf.get('peak_phys_mb') or 0):.1f} MB</div></div>"
            f"<div class='kpi'><div class='label'>冷却 CPU / 内存</div><div class='val'>{float(c.get('avg_cpu_pct') or 0):.2f}% / {float(c.get('phys_mb') or 0):.1f} MB</div></div>"
            f"<div class='kpi'><div class='label'>净增内存 / FDs</div><div class='val'>{float(perf.get('net_mem_delta_mb') or 0):+.2f} MB / {int(perf.get('net_fds_delta') or 0):+d}</div></div>"
            "</div>"
            f"{perf_svg_inline}"
            f"{anom_html}"
            "<table style='margin-top:12px;'><thead><tr><th>阶段</th><th>Avg/Peak CPU</th><th>系统CPU</th><th>起始→峰值→结束(MB)</th><th>波峰增量</th><th>唤醒</th><th>判定</th><th>说明</th></tr></thead>"
            f"<tbody>{''.join(ev_rows_html)}</tbody></table>"
            "</section>"
        )

    return f"""<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>QA Report - {html.escape(str(meta['project']))} ({html.escape(status)})</title>
  <style>
    :root {{ color-scheme: light dark; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }}
    body {{ max-width: 1120px; margin: 28px auto; padding: 0 20px 48px; line-height: 1.55; background: #f6f8fa; color: #1f2328; }}
    h1 {{ margin: 0 0 12px; font-size: 24px; }}
    h2 {{ margin: 0 0 12px; font-size: 18px; }}
    .meta-grid {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 12px; margin: 16px 0 20px; }}
    .kpi, .card {{ background: #fff; border: 1px solid #d0d7de; border-radius: 10px; padding: 16px; margin-bottom: 16px; }}
    .kpi .label {{ font-size: 12px; color: #656d76; text-transform: uppercase; }}
    .kpi .val {{ font-size: 18px; font-weight: 600; margin-top: 4px; word-break: break-all; }}
    .badge {{ display: inline-block; padding: 2px 10px; border-radius: 999px; font-weight: 600; font-size: 12px; }}
    .badge-pass {{ background: #dafbe1; color: #116329; }}
    .badge-fail {{ background: #ffebe9; color: #cf222e; }}
    .badge-blocked, .badge-partial {{ background: #fff8c5; color: #9a6700; }}
    .warn-box {{ border-color: #d4a72c; background: #fffdf0; }}
    .err-box {{ border-color: #cf222e; background: #fff5f5; }}
    table {{ width: 100%; border-collapse: collapse; font-size: 14px; }}
    th, td {{ border-bottom: 1px solid #e5e7eb; padding: 8px 10px; text-align: left; vertical-align: top; }}
    th {{ background: #f3f4f6; }}
    .gallery {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(360px, 1fr)); gap: 16px; }}
    .shot-card {{ margin: 0; border: 1px solid #d0d7de; border-radius: 8px; overflow: hidden; background: #fafbfc; }}
    .shot-card figcaption {{ padding: 10px 12px; font-size: 13px; border-bottom: 1px solid #d0d7de; display: flex; justify-content: space-between; gap: 8px; flex-wrap: wrap; }}
    .shot-card img {{ display: block; width: 100%; height: auto; }}
    pre {{ white-space: pre-wrap; word-break: break-word; background: #f3f4f6; padding: 10px; border-radius: 6px; font-size: 12px; }}
    .muted {{ color: #656d76; }}
  </style>
</head>
<body>
  <h1>QA 实测报告 — <code>{html.escape(str(meta['project']))}</code> <span class="badge {badge_cls}">{html.escape(status)}</span></h1>
  <div class="meta-grid">
    <div class="kpi"><div class="label">执行时间</div><div class="val">{html.escape(str(meta['generated_at_local']))}</div></div>
    <div class="kpi"><div class="label">分支 / Commit</div><div class="val">{html.escape(str(meta['branch']))} @ <code>{html.escape(str(meta['short_sha']))}</code></div></div>
    <div class="kpi"><div class="label">总耗时</div><div class="val">{meta['elapsed_sec']:.2f}s</div></div>
    <div class="kpi"><div class="label">真实 API 成本</div><div class="val">${meta['total_cost_usd']:.6f} USD</div></div>
    <div class="kpi"><div class="label">有效截图凭证</div><div class="val">{meta['valid_screenshot_count']} 张</div></div>
  </div>
  {error_section}
  {blocked_section}
  <section class="card">
    <h2>测试环境与隔离说明</h2>
    <ul>{notes_items or '<li>无补充说明</li>'}</ul>
  </section>
  <section class="card">
    <h2>分步执行明细（完全模拟真人操作）</h2>
    <table>
      <thead><tr><th>#</th><th>测试步骤</th><th>状态</th><th>耗时</th><th>验证说明</th><th>截图</th></tr></thead>
      <tbody>{''.join(step_rows_html) or '<tr><td colspan="6" class="muted">无步骤记录</td></tr>'}</tbody>
    </table>
  </section>
  <section class="card">
    <h2>实测过程截图凭证</h2>
    <div class="gallery">{''.join(shots_html)}</div>
  </section>
  {cost_section}
  {perf_section}
  <section class="card">
    <h2><code>MANUAL_VERIFY</code>（物理硬件边界）</h2>
    <ul>{manual_items or '<li>无</li>'}</ul>
  </section>
</body>
</html>
"""


def update_index_md(reports_root: Path) -> Path:
    entries: list[dict[str, Any]] = []
    for child in reports_root.iterdir():
        if not child.is_dir():
            continue
        meta_file = child / "meta.json"
        if not meta_file.is_file():
            continue
        try:
            m = json.loads(meta_file.read_text(encoding="utf-8"))
            if isinstance(m, dict):
                m["_dir_name"] = child.name
                entries.append(m)
        except (OSError, json.JSONDecodeError):
            continue

    entries.sort(key=lambda x: str(x.get("generated_at_utc") or ""), reverse=True)
    lines = [
        f"# QA 实测历史索引 — `{PROJECT_NAME}`",
        "",
        "- 最新报告: [LATEST.md](LATEST.md) | [LATEST.html](LATEST.html)",
        "",
        "| 时间 (Local) | Kind | Commit | 状态 | 耗时(s) | API 成本(USD) | 截图数 | 报告链接 |",
        "| --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for e in entries:
        d = e["_dir_name"]
        lines.append(
            f"| {e.get('generated_at_local', '')} | `{e.get('kind', '')}` | `{e.get('short_sha', '')}` | "
            f"{_status_badge(str(e.get('status', 'FAIL')))} | {float(e.get('elapsed_sec') or 0.0):.2f} | "
            f"`${float(e.get('total_cost_usd') or 0.0):.6f}` | {int(e.get('valid_screenshot_count') or 0)} | "
            f"[MD]({d}/report.md) · [HTML]({d}/report.html) |"
        )
    lines.append("")
    index_path = reports_root / "INDEX.md"
    index_path.write_text("\n".join(lines), encoding="utf-8")
    return index_path


def write_qa_report(
    run_dir: Path,
    *,
    repo_root: Path | None = None,
    project: str = PROJECT_NAME,
    kind: str = "live-e2e",
    status: str,
    steps: list[dict[str, Any]],
    screenshots: list[dict[str, Any]],
    cost_rows: list[dict[str, Any]] | None = None,
    perf_summary: dict[str, Any] | None = None,
    total_cost_usd: float = 0.0,
    elapsed_sec: float = 0.0,
    notes: list[str] | None = None,
    blocked_reasons: list[str] | None = None,
    manual_verify: list[str] | None = None,
    error_summary: str = "",
) -> dict[str, Any]:
    root = (repo_root or default_repo_root()).resolve()
    reports_root = root / "qa-reports"
    reports_root.mkdir(parents=True, exist_ok=True)
    run_dir.mkdir(parents=True, exist_ok=True)
    shots_dir = run_dir / "screenshots"
    shots_dir.mkdir(parents=True, exist_ok=True)

    git_info = collect_git_info(root)
    bug_stamp = read_bug_stamp(root)
    runtime_hash = compute_runtime_tree_hash(root)

    verified_shots: list[dict[str, Any]] = []
    valid_count = 0
    for sh in screenshots:
        fname = Path(str(sh["file"])).name
        shot_path = shots_dir / fname
        ok, size_bytes, reason = verify_png(shot_path)
        if ok:
            valid_count += 1
        verified_shots.append(
            {
                "file": fname,
                "caption": str(sh.get("caption") or fname),
                "size_bytes": size_bytes,
                "valid": ok,
                "reason": reason,
            }
        )

    now_local = datetime.now()
    now_utc = datetime.now(timezone.utc)
    meta: dict[str, Any] = {
        "project": project,
        "kind": kind,
        "status": str(status).upper(),
        "run_id": run_dir.name,
        "generated_at_local": now_local.strftime("%Y-%m-%d %H:%M:%S"),
        "generated_at_utc": now_utc.isoformat(),
        "branch": git_info["branch"],
        "head_sha": git_info["head_sha"],
        "short_sha": git_info["short_sha"],
        "dirty_files": git_info["dirty_files"],
        "runtime_tree_hash": runtime_hash,
        "elapsed_sec": round(float(elapsed_sec), 3),
        "total_cost_usd": round(float(total_cost_usd), 8),
        "steps": steps,
        "screenshots": verified_shots,
        "valid_screenshot_count": valid_count,
        "cost_rows": cost_rows or [],
        "notes": notes or [],
        "blocked_reasons": blocked_reasons or [],
        "manual_verify": manual_verify or [],
        "error_summary": error_summary,
        "bug_stamp": bug_stamp,
    }
    if isinstance(perf_summary, dict):
        meta["perf_summary"] = perf_summary

    (run_dir / "meta.json").write_text(json.dumps(meta, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    perf_svg_inline = ""
    if isinstance(perf_summary, dict):
        svg_name = str(perf_summary.get("chart_svg_file") or "perf_chart.svg")
        svg_path = run_dir / svg_name
        if svg_path.is_file():
            try:
                perf_svg_inline = svg_path.read_text(encoding="utf-8")
            except OSError:
                perf_svg_inline = ""

    md_run = _render_markdown(meta, img_prefix="screenshots/")
    html_run = _render_html(meta, img_prefix="screenshots/", perf_svg_inline=perf_svg_inline)
    (run_dir / "report.md").write_text(md_run, encoding="utf-8")
    (run_dir / "report.html").write_text(html_run, encoding="utf-8")

    md_latest = _render_markdown(meta, img_prefix=f"{run_dir.name}/screenshots/")
    html_latest = _render_html(meta, img_prefix=f"{run_dir.name}/screenshots/", perf_svg_inline=perf_svg_inline)
    (reports_root / "LATEST.md").write_text(md_latest, encoding="utf-8")
    (reports_root / "LATEST.html").write_text(html_latest, encoding="utf-8")
    update_index_md(reports_root)
    return meta


def write_live_e2e_stamp(
    repo_root: Path,
    run_dir: Path,
    meta: dict[str, Any],
    *,
    min_screenshots: int = MIN_SCREENSHOTS,
) -> Path:
    root = repo_root.resolve()
    if str(meta.get("status", "")).upper() != "PASS":
        raise RuntimeError(f"Refusing to write .live-e2e.passed for status={meta.get('status')!r}")

    valid_shots = [s for s in (meta.get("screenshots") or []) if s.get("valid")]
    if len(valid_shots) < min_screenshots:
        raise RuntimeError(
            f"Refusing to write .live-e2e.passed: only {len(valid_shots)} valid PNG screenshots "
            f"(minimum required: {min_screenshots})"
        )

    rel_run = run_dir.resolve().relative_to(root).as_posix()
    stamp = {
        "project": meta["project"],
        "status": "PASS",
        "kind": meta["kind"],
        "head_sha": meta["head_sha"],
        "runtime_tree_hash": meta["runtime_tree_hash"],
        "verified_at": meta["generated_at_utc"],
        "elapsed_sec": meta["elapsed_sec"],
        "total_cost_usd": meta["total_cost_usd"],
        "run_dir": rel_run,
        "report_md": f"{rel_run}/report.md",
        "report_html": f"{rel_run}/report.html",
        "screenshots": [f"{rel_run}/screenshots/{s['file']}" for s in valid_shots],
    }
    stamp_path = root / ".live-e2e.passed"
    stamp_path.write_text(json.dumps(stamp, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return stamp_path


def check_stamp(repo_root: Path | None = None, *, min_screenshots: int = MIN_SCREENSHOTS) -> int:
    root = (repo_root or default_repo_root()).resolve()
    stamp_path = root / ".live-e2e.passed"
    if not stamp_path.is_file():
        print(
            f"MISSING_STAMP: {stamp_path} not found. Run './scripts/run_live_e2e.sh' (or verify_all.sh) first.",
            file=sys.stderr,
        )
        return 1
    try:
        stamp = json.loads(stamp_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"INVALID_STAMP: failed to parse {stamp_path}: {exc}", file=sys.stderr)
        return 1

    if str(stamp.get("status", "")).upper() != "PASS":
        print(f"INVALID_STAMP: status={stamp.get('status')!r} != 'PASS'", file=sys.stderr)
        return 1

    expected_hash = compute_runtime_tree_hash(root)
    if stamp.get("runtime_tree_hash") != expected_hash:
        print(
            "STALE_STAMP: Runtime code or live-E2E files changed since last Live E2E run. "
            "Re-run live E2E before pushing/deploying.",
            file=sys.stderr,
        )
        return 1

    report_md = root / str(stamp.get("report_md") or "")
    report_html = root / str(stamp.get("report_html") or "")
    if not report_md.is_file() or not report_html.is_file():
        print(
            f"MISSING_REPORT: Report files missing ({stamp.get('report_md')}, {stamp.get('report_html')}). Re-run live E2E.",
            file=sys.stderr,
        )
        return 1

    shots = stamp.get("screenshots") or []
    if len(shots) < min_screenshots:
        print(
            f"INVALID_SCREENSHOT: Only {len(shots)} screenshot(s) recorded in stamp (min {min_screenshots}).",
            file=sys.stderr,
        )
        return 1

    for rel in shots:
        ok, _sz, reason = verify_png(root / str(rel))
        if not ok:
            print(f"INVALID_SCREENSHOT: {rel} ({reason}). Re-run live E2E.", file=sys.stderr)
            return 1

    print(
        f"LIVE_E2E_STAMP_OK: project={stamp.get('project')} shots={len(shots)} "
        f"cost=${float(stamp.get('total_cost_usd') or 0.0):.6f} elapsed={float(stamp.get('elapsed_sec') or 0.0):.2f}s "
        f"report={stamp.get('report_md')}"
    )
    return 0


def _emit_from_json(json_path: Path, write_stamp_flag: bool) -> int:
    root = default_repo_root().resolve()
    payload = json.loads(json_path.read_text(encoding="utf-8"))
    kind = str(payload.get("kind") or "live-e2e")
    raw_run_dir = str(payload.get("run_dir") or "").strip()
    run_dir = Path(raw_run_dir) if raw_run_dir else init_run_dir(root, kind=kind)[0]

    meta = write_qa_report(
        run_dir,
        repo_root=root,
        project=str(payload.get("project") or PROJECT_NAME),
        kind=kind,
        status=str(payload.get("status") or "FAIL"),
        steps=list(payload.get("steps") or []),
        screenshots=list(payload.get("screenshots") or []),
        cost_rows=list(payload.get("cost_rows") or []),
        perf_summary=payload.get("perf_summary") if isinstance(payload.get("perf_summary"), dict) else None,
        total_cost_usd=float(payload.get("total_cost_usd") or 0.0),
        elapsed_sec=float(payload.get("elapsed_sec") or 0.0),
        notes=list(payload.get("notes") or []),
        blocked_reasons=list(payload.get("blocked_reasons") or []),
        manual_verify=list(payload.get("manual_verify") or []),
        error_summary=str(payload.get("error_summary") or ""),
    )
    print(f"QA Report MD:   {run_dir / 'report.md'}")
    print(f"QA Report HTML: {run_dir / 'report.html'}")
    print(f"QA Latest MD:   {root / 'qa-reports' / 'LATEST.md'}")
    if write_stamp_flag and meta["status"] == "PASS":
        stamp = write_live_e2e_stamp(root, run_dir, meta)
        print(f"Live E2E Stamp: {stamp}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="QA report generator and .live-e2e.passed verifier.")
    parser.add_argument("--check-stamp", action="store_true", help="Verify .live-e2e.passed against current runtime files & reports.")
    parser.add_argument("--print-hash", action="store_true", help="Print current runtime tree SHA-256.")
    parser.add_argument("--emit-from-json", help="Generate QA report from a JSON payload file.")
    parser.add_argument("--write-stamp", action="store_true", help="With --emit-from-json, write .live-e2e.passed when status==PASS.")
    args = parser.parse_args()

    if args.check_stamp:
        return check_stamp(default_repo_root())
    if args.print_hash:
        print(compute_runtime_tree_hash(default_repo_root()))
        return 0
    if args.emit_from_json:
        return _emit_from_json(Path(args.emit_from_json), args.write_stamp)

    parser.print_help()
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
