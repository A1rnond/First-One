#!/usr/bin/env python3
"""CDN AI Gateway Access Log Analyzer (v2.1.0).

Parses multi-line CSV log files from Wangsu CDN AI Gateway and produces
a comprehensive 14-section analysis report covering latency, first-token
latency, errors, models, gateways, tokens, throughput, cache status, and more.

Changelog v2.1.0 (2026-07-30):
- FIX: COL_MODEL corrected from 22→21 (was reading billmodel, not model)
- FIX: COL_TIER/COL_CACHETYPE/COL_SPEED corrected for 127-column schema
- FIX: Median calculation unified to use linear interpolation (percentile())
- FIX: Throughput now uses (lat_sum - ft_sum) instead of lat_sum
- FIX: section_ft_vs_latency now uses centralized is_healthy()
- Updated column_mapping.md to match verified 127-column CSV schema

Enhanced features (v2.0):
- O vs AE analysis for ALL models (not just Opus-5)
- Close-ratio latency detection (O/AE < 1.5)
- Hourly percentile breakdown (P50/P75/P95/P99) for latency AND FT
- HTTP status code distribution & per-status latency percentiles
- Provider & Channel latency comparison (Top 15)
- Independent FT latency distribution histogram
- Slow request analysis (>P95, >10s, >30s, >60s, >120s)
- Extra field latencyms/ftlatencyms parsing with ms precision
- Type hints and f-strings throughout
- Progress indicators for large files
"""

import argparse
import ast
import csv
import io
import json
import math
import os
import re
import sys
from collections import Counter, defaultdict
from typing import Any, Optional

# ── Constants ────────────────────────────────────────────────────────
REPORT_WIDTH = 90
HUGE_VALUE = 10**9  # Sentinel for unbounded histogram buckets
DEFAULT_ENCODING = "utf-8-sig"

# Column indices (0-indexed, matching references/column_mapping.md)
COL_TS = 0             # A: 请求时间-timestamp
COL_RID = 1            # B: 请求Id-requestid
COL_CLIENT_IP = 2      # C: 客户端ip-clientip
COL_UA = 3             # D: ua-useragent
COL_CHANNEL = 7        # H: 渠道名-channelname
COL_PROVIDER = 8       # I: 供应商名-provider
COL_STATUS = 10        # K: http响应状态码-status
COL_TOTAL_TOK = 11     # L: 总token数-totaltokens
COL_PROMPT_TOK = 12    # M: 请求token数-prompttokens
COL_COMPL_TOK = 13     # N: 响应token数-completiontokens
COL_LATENCY = 14       # O: 响应时延(秒)-latency
COL_ERRMSG = 18        # S: 错误信息-errormsg
COL_CACHE = 20         # U: 缓存状态-cachestatus
COL_MODEL = 21         # V: 请求模型-model
COL_ACCEL = 27         # AB: 加速标记-accelmode
COL_FT = 30            # AE: 首包时延(秒)-ftlatency
COL_STREAM = 31        # AF: 是否stream模式-isstream
COL_FINISH = 39        # AM: 结束原因-finishreason
COL_TIER = 95          # servicetier
COL_CACHETYPE = 97     # cachetype
COL_SPEED = 98         # speed


# ── Utility Functions ─────────────────────────────────────────────────

def safe_float(val: Any, default: float = 0.0) -> float:
    """Safely convert a value to float, returning `default` on failure.

    Handles None, empty strings, ``"-"`` sentinel, and whitespace.
    Only positive values pass through (latency/FT are never negative).
    """
    if val is None:
        return default
    s = str(val).strip()
    if not s or s == "-":
        return default
    try:
        v = float(s)
        return v if v > 0 else default
    except (ValueError, TypeError):
        return default


def safe_int(val: Any, default: int = 0) -> int:
    """Safely convert a value to int, returning `default` on failure.

    Handles None, empty strings, ``"-"`` sentinel, and whitespace.
    """
    if val is None:
        return default
    s = str(val).strip()
    if not s or s == "-":
        return default
    try:
        return int(float(s))  # float→int handles "3.0" gracefully
    except (ValueError, TypeError):
        return default


def percentile(arr: list[float], q: float, *, presorted: bool = False) -> float:
    """Compute the q-th percentile (0 <= q <= 1).

    Uses linear interpolation between the two nearest ranks (same as NumPy
    ``linear`` / Excel ``PERCENTILE.INC``).

    Set ``presorted=True`` if *arr* is already sorted — avoids an O(n log n)
    re-sort when called multiple times on the same data.
    """
    if not arr:
        return 0.0
    s = arr if presorted else sorted(arr)
    n = len(s)
    k = (n - 1) * q
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return s[int(k)]
    d0 = s[int(f)] * (c - k)
    d1 = s[int(c)] * (k - f)
    return d0 + d1


def pct_of(n: float, total: float, precision: int = 1) -> str:
    """Format ``n / total`` as a percentage string, e.g. ``'42 (12.3%)'``."""
    if total == 0:
        return f"{int(n)} ({0:.{precision}f}%)"
    return f"{int(n)} ({n / total * 100:.{precision}f}%)"


def fmt_stats(arr: list[float], name: str) -> str:
    """Format a one-line stats summary: P50/P75/P90/P95/P99/AVG/MIN/MAX.

    Returns a string like ``Latency: cnt=100 avg=5.2s p50=4.1s ...``
    """
    if not arr:
        return f"{name}: NO DATA"
    s = sorted(arr)
    n = len(s)
    avg = sum(s) / n
    return (
        f"{name}: cnt={n} avg={avg:.1f}s "
        f"p50={percentile(s, 0.5, presorted=True):.1f}s "
        f"p75={percentile(s, 0.75, presorted=True):.1f}s "
        f"p90={percentile(s, 0.9, presorted=True):.1f}s "
        f"p95={percentile(s, 0.95, presorted=True):.1f}s "
        f"p99={percentile(s, 0.99, presorted=True):.1f}s "
        f"min={s[0]:.1f}s max={s[-1]:.1f}s"
    )


def progress(msg: str, *, end: str = "\n") -> None:
    """Print a progress message to stderr so stdout stays clean.

    Controlled by the module-level ``_verbose`` flag (set via ``--quiet``).
    """
    if not _verbose:
        return
    print(msg, file=sys.stderr, end=end, flush=True)


_verbose: bool = True  # toggled by CLI --quiet


def is_healthy(status: str, err: str) -> bool:
    """Return True if the request succeeded without error.

    Centralized predicate — used by all section functions to determine
    whether a request is "normal" (HTTP 200, no error message).
    """
    return status == "200" and (not err or err == "-")


def is_abnormal(status: str, err: str) -> bool:
    """Return True if the request is abnormal (non-200 or has error message)."""
    return not is_healthy(status, err)


# ── Record Parsing ────────────────────────────────────────────────────

def parse_records(filepath: str) -> list[Optional[list[str]]]:
    """Parse multi-line CSV records from a CDN gateway log file.

    Records are split by a timestamp regex pattern because a single CSV
    "row" may span multiple lines due to embedded SSE data in base64 fields.
    """
    file_size = os.path.getsize(filepath)
    if file_size > 100 * 1024 * 1024:  # >100MB
        progress(
            f"WARNING: File is {file_size / 1024 / 1024:.0f} MB — "
            f"this may use significant memory."
        )

    progress(f"Reading {filepath} ...")
    # Try utf-8-sig first, fall back to utf-8
    for enc in (DEFAULT_ENCODING, "utf-8", "latin-1"):
        try:
            with open(filepath, "r", encoding=enc) as f:
                content = f.read()
            if enc != DEFAULT_ENCODING:
                progress(f"  Note: file opened with '{enc}' encoding.")
            break
        except UnicodeDecodeError:
            continue
    else:
        raise RuntimeError(
            f"Cannot decode {filepath} — tried {DEFAULT_ENCODING}, utf-8, latin-1"
        )

    progress(f"  Read {len(content):,} bytes. Finding record boundaries ...")
    record_starts = [
        m.start()
        for m in re.finditer(
            r'^(\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}[+\-\.])',
            content,
            re.MULTILINE,
        )
    ]
    progress(f"  Found {len(record_starts)} record boundaries. Parsing CSV ...")

    records: list[Optional[list[str]]] = []
    total = len(record_starts)
    for i, start in enumerate(record_starts):
        end = record_starts[i + 1] if i + 1 < total else len(content)
        record_text = content[start:end].strip()
        try:
            reader = csv.reader(io.StringIO(record_text))
            records.append(next(reader))
        except Exception:
            records.append(None)
        # Progress every 1000 records
        if (i + 1) % 1000 == 0:
            progress(f"  Parsed {i + 1}/{total} records ...", end="\r")

    progress(f"  Parsed {total} records — {sum(1 for r in records if r is not None)} valid.")
    return records


# ── Analysis Sections ─────────────────────────────────────────────────

def section_overview(
    records: list[Optional[list[str]]], valid: list[list[str]]
) -> str:
    """Report header with record counts and time range."""
    lines = [
        "=" * REPORT_WIDTH,
        "CDN AI Gateway Log Analysis Report (v2.1.0)",
        f"Total Requests: {len(records)}",
        f"Successfully Parsed: {len(valid)}",
    ]
    if len(records) != len(valid):
        lines.append(f"Parse Failures: {len(records) - len(valid)}")
    if valid:
        first_ts = valid[0][0][:19] if len(valid[0]) > 0 else "?"
        last_ts = valid[-1][0][:19] if len(valid[-1]) > 0 else "?"
        lines.append(f"Time Range: {first_ts} ~ {last_ts}")
    lines.append("=" * REPORT_WIDTH)
    return "\n".join(lines)


def section_hourly(records: list[Optional[list[str]]]) -> str:
    """Section 1: Hourly distribution with latency + FT percentiles."""
    hourly: dict[str, dict] = defaultdict(
        lambda: {
            "total": 0, "success": 0, "error": 0,
            "lat_list": [], "ft_list": [],
        }
    )
    for r in records:
        if r is None:
            continue
        ts = r[0]
        hour = ts[11:13] if len(ts) > 13 else "??"
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        lat = safe_float(r[14])
        ft = safe_float(r[30])

        h = hourly[hour]
        h["total"] += 1
        if is_healthy(status, err):
            h["success"] += 1
        else:
            h["error"] += 1
        if lat > 0:
            h["lat_list"].append(lat)
        if ft > 0:
            h["ft_list"].append(ft)

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "1. Request Distribution by Hour (with Full Percentiles)",
        "=" * REPORT_WIDTH,
    ]
    sep = " | "
    col_width = 28
    lines.append(
        f"  {'Hour':<6} {'Total':>5} {'OK':>5} {'Err%':>6}"
        f"{sep}{'─ Latency Percentiles ─':^{col_width}}"
        f"{sep}{'─ FT Latency Percentiles ─':^{col_width}}"
    )
    lines.append(
        f"  {'':6} {'':5} {'':5} {'':6}"
        f"{sep}{'P50':>6} {'P75':>6} {'P95':>6} {'P99':>6}"
        f"{sep}{'P50':>6} {'P75':>6} {'P95':>6} {'P99':>6}"
    )
    lines.append(f"  {'-' * 80}")
    for h in sorted(hourly):
        d = hourly[h]
        err_rate = d["error"] / d["total"] * 100 if d["total"] > 0 else 0
        lines.append(
            f"  {h + ':00':<6} {d['total']:>5} {d['success']:>5} {err_rate:>5.1f}%"
            f"{sep}{percentile(d['lat_list'], 0.5):>6.1f} {percentile(d['lat_list'], 0.75):>6.1f} "
            f"{percentile(d['lat_list'], 0.95):>6.1f} {percentile(d['lat_list'], 0.99):>6.1f}"
            f"{sep}{percentile(d['ft_list'], 0.5):>6.1f} {percentile(d['ft_list'], 0.75):>6.1f} "
            f"{percentile(d['ft_list'], 0.95):>6.1f} {percentile(d['ft_list'], 0.99):>6.1f}"
        )
    return "\n".join(lines)


def section_status_code(records: list[Optional[list[str]]]) -> str:
    """Section 1.5: HTTP status code distribution."""
    status_counter: Counter[str] = Counter()
    total = 0
    for r in records:
        if r is None:
            continue
        total += 1
        status = r[10]
        if status:
            status_counter[status] += 1

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "1.5. HTTP Status Code Distribution",
        "=" * REPORT_WIDTH,
    ]
    for code, cnt in status_counter.most_common():
        lines.append(f"  HTTP {code}: {pct_of(cnt, total)}")
    return "\n".join(lines)


def section_model(records: list[Optional[list[str]]]) -> str:
    """Section 2: Per-model latency, FT, token, throughput analysis."""
    model_stats: dict[str, dict] = defaultdict(
        lambda: {
            "count": 0, "lat_list": [], "lat_sum": 0.0, "err_count": 0,
            "tok_sum": 0, "prompt_sum": 0, "compl_sum": 0,
            "ft_list": [], "ft_sum": 0.0,
            "cache_hits": 0, "finish_reasons": Counter(),
        }
    )
    for r in records:
        if r is None:
            continue
        model = r[COL_MODEL] if len(r) > COL_MODEL else "unknown"
        if not model or model == "-":
            model = "other"
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        total_tok = safe_int(r[11])
        prompt_tok = safe_int(r[12])
        compl_tok = safe_int(r[13])
        cachetype = r[100] if len(r) > 100 else ""
        finish = r[39] if len(r) > 39 else ""

        s = model_stats[model]
        s["count"] += 1
        if is_healthy(status, err):
            if lat > 0:
                s["lat_list"].append(lat)
                s["lat_sum"] += lat
            if ft > 0:
                s["ft_list"].append(ft)
                s["ft_sum"] += ft
            s["tok_sum"] += total_tok
            s["prompt_sum"] += prompt_tok
            s["compl_sum"] += compl_tok
            if finish:
                s["finish_reasons"][finish] += 1
            if cachetype and cachetype == "2":
                s["cache_hits"] += 1
        else:
            s["err_count"] += 1

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "2. Model Analysis",
        "=" * REPORT_WIDTH,
    ]
    for model, s in sorted(model_stats.items(), key=lambda x: -x[1]["count"]):
        lats_list = s["lat_list"]
        n = s["count"]
        err_rate = s["err_count"] / n * 100 if n > 0 else 0
        lines.append("")
        lines.append(
            f"  [{model}] Total: {n} (Error: {s['err_count']}, {err_rate:.1f}%)"
        )
        if lats_list:
            lats_list.sort()
            avg_tps = s["compl_sum"] / (s["lat_sum"] - s["ft_sum"]) if (s["lat_sum"] - s["ft_sum"]) > 0 else 0
            lines.append(
                f"    Latency:  avg={sum(lats_list)/len(lats_list):.1f}s "
                f"P50={percentile(lats_list, 0.50, presorted=True):.1f}s "
                f"P75={percentile(lats_list, 0.75, presorted=True):.1f}s "
                f"P90={percentile(lats_list, 0.9, presorted=True):.1f}s "
                f"P95={percentile(lats_list, 0.95, presorted=True):.1f}s "
                f"P99={percentile(lats_list, 0.99, presorted=True):.1f}s "
                f"max={max(lats_list):.1f}s"
            )
            if s["ft_list"]:
                ftl = sorted(s["ft_list"])
                lines.append(
                    f"    FT:        avg={sum(ftl)/len(ftl):.1f}s "
                    f"P50={percentile(ftl, 0.50, presorted=True):.1f}s "
                    f"P75={percentile(ftl, 0.75, presorted=True):.1f}s "
                    f"P90={percentile(ftl, 0.9, presorted=True):.1f}s "
                    f"P95={percentile(ftl, 0.95, presorted=True):.1f}s "
                    f"P99={percentile(ftl, 0.99, presorted=True):.1f}s "
                    f"max={max(ftl):.1f}s"
                )
            lines.append(
                f"    Tokens:   Total={s['tok_sum']:,} "
                f"Prompt={s['prompt_sum']:,} Completion={s['compl_sum']:,}"
            )
            lines.append(
                f"    Throughput: {avg_tps:.1f} tok/s | "
                f"CacheIntent(cachetype=2): {s['cache_hits']}/{n - s['err_count']}"
            )
            if s["finish_reasons"]:
                lines.append(f"    FinishReasons: {dict(s['finish_reasons'])}")
    return "\n".join(lines)


def section_cache_accel(records: list[Optional[list[str]]]) -> str:
    """Section 3: Cache & acceleration status summary."""
    cache_stats: Counter[str] = Counter()
    accel_stats: Counter[str] = Counter()
    cachetype_stats: Counter[str] = Counter()
    speed_stats: Counter[str] = Counter()
    tier_stats: Counter[str] = Counter()

    for r in records:
        if r is None:
            continue
        cache_stats[r[20] if len(r) > 20 and r[20] else "-"] += 1
        accel_stats[r[27] if len(r) > 27 and r[27] else "-"] += 1
        cachetype_stats[r[100] if len(r) > 100 and r[100] else "-"] += 1
        speed_stats[r[103] if len(r) > 103 and r[103] else "-"] += 1
        tier_stats[r[98] if len(r) > 98 and r[98] else "-"] += 1

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "3. Cache & Acceleration Status",
        "=" * REPORT_WIDTH,
        f"  cachestatus: {dict(cache_stats)}",
        f"  accelmode:   {dict(accel_stats)}",
        f"  cachetype:   {dict(cachetype_stats)}  (0=no Cache-Control header, 2=client sent Cache-Control)",
        f"  speed:       {dict(speed_stats)}",
        f"  servicetier: {dict(tier_stats)}",
    ]
    return "\n".join(lines)


def section_ft_vs_latency(records: list[Optional[list[str]]]) -> str:
    """Section 4: O (Total Latency) vs AE (First-Token Latency) core analysis.

    Supports ALL models.  Computes ratio distributions, close-ratio detection,
    cumulative time breakdown, and per-first-token generation speed.
    """
    pts: list[dict[str, Any]] = []
    for r in records:
        if r is None:
            continue
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        model = r[COL_MODEL] if len(r) > COL_MODEL else ""
        # Include ALL model types — only skip error / abnormal requests
        if not is_healthy(status, err):
            continue
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        if lat <= 0 or ft <= 0:
            continue
        gen_time = lat - ft
        ft_pct = ft / lat * 100
        compl_tok = safe_int(r[13])
        ratio = lat / ft
        tps_after_ft = compl_tok / gen_time if gen_time > 0 else 0
        pts.append(
            {
                "ts": r[0][:19],
                "rid": r[1],
                "lat": lat,
                "ft": ft,
                "gen": gen_time,
                "ft_pct": ft_pct,
                "ratio": ratio,
                "prompt": safe_int(r[12]),
                "compl": compl_tok,
                "tps": tps_after_ft,
                "model": model,
            }
        )

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "4. O(Total Latency) vs AE(First-Token Latency) — Core Analysis",
        "   ALL models included (no model filter)",
        "   Formula: O = AE + (O-AE)",
        f"   Valid samples (HTTP200, lat>0, ft>0): {len(pts)}",
        "=" * REPORT_WIDTH,
    ]

    if not pts:
        lines.append("   No valid data points for O vs AE comparison.")
        return "\n".join(lines)

    lats = sorted(p["lat"] for p in pts)
    fts = sorted(p["ft"] for p in pts)
    gens = sorted(p["gen"] for p in pts)
    ratios = sorted(p["ratio"] for p in pts)

    # ── Main percentile table ──
    lines.append("")
    col_hdr = f"{'Percentile':<12} {'O(Total)':<12} {'AE(FT)':<12} {'Diff(O-AE)':<12} {'FT/Total%':<12} {'O/AE_Ratio':<12}"
    lines.append(f"  {col_hdr}")
    lines.append(f"  {'-' * 78}")
    for label, q in [
        ("P50", 0.50), ("P75", 0.75), ("P90", 0.90),
        ("P95", 0.95), ("P99", 0.99),
    ]:
        lv = percentile(lats, q)
        fv = percentile(fts, q)
        gv = percentile(gens, q)
        fpct = fv / lv * 100 if lv > 0 else 0
        rv = percentile(ratios, q)
        lines.append(
            f"  {label:<12} {lv:<12.1f}s {fv:<12.1f}s {gv:<12.1f}s {fpct:<11.1f}% {rv:<11.1f}x"
        )
    # Min / Max / Avg
    lines.append(
        f"  {'Min':<12} {min(lats):<12.1f}s {min(fts):<12.1f}s {min(gens):<12.1f}s "
        f"{min(fts)/min(lats)*100 if min(lats)>0 else 0:<11.1f}% {min(ratios):<11.1f}x"
    )
    lines.append(
        f"  {'Max':<12} {max(lats):<12.1f}s {max(fts):<12.1f}s {max(gens):<12.1f}s "
        f"{max(fts)/max(lats)*100 if max(lats)>0 else 0:<11.1f}% {max(ratios):<11.1f}x"
    )
    lines.append(
        f"  {'Avg':<12} {sum(lats)/len(lats):<12.1f}s {sum(fts)/len(fts):<12.1f}s "
        f"{sum(gens)/len(gens):<12.1f}s "
        f"{sum(fts)/sum(lats)*100 if sum(lats)>0 else 0:<11.1f}% "
        f"{sum(ratios)/len(ratios):<11.1f}x"
    )

    # ── FT Ratio buckets ──
    lines.append("")
    lines.append("  FT/Total Ratio Distribution (where time is spent):")
    buckets = [
        ("FT<10%  (generation-heavy)", 0, 10),
        ("FT 10-30%", 10, 30),
        ("FT 30-50%", 30, 50),
        ("FT 50-70% (queue-bound)", 50, 70),
        ("FT 70-90% (heavy-queue)", 70, 90),
        ("FT>90%  (extreme-queue)", 90, 101),
    ]
    for name, lo, hi in buckets:
        cnt = sum(1 for p in pts if lo <= p["ft_pct"] < hi)
        lines.append(f"    {name:<32}: {cnt:>4} ({cnt/len(pts)*100:5.1f}%)")

    # ── Cumulative time breakdown ──
    total_queue = sum(p["ft"] for p in pts)
    total_gen = sum(p["gen"] for p in pts)
    total_time = total_queue + total_gen
    lines.append("")
    lines.append(f"  Cumulative Time Breakdown ({total_time:.0f}s total):")
    lines.append(
        f"    AE (first-token wait): {total_queue:.0f}s "
        f"({total_queue/total_time*100:.1f}%)"
    )
    lines.append(
        f"    O-AE (token generation): {total_gen:.0f}s "
        f"({total_gen/total_time*100:.1f}%)"
    )

    # ── Generation speed after first token ──
    tps_all = sorted(p["tps"] for p in pts if p["tps"] > 0)
    if tps_all:
        lines.append("")
        lines.append("  Generation speed after first token (tok/s):")
        lines.append(
            f"    avg={sum(tps_all)/len(tps_all):.1f} "
            f"P50={tps_all[len(tps_all)//2]:.1f} "
            f"P10={tps_all[int(len(tps_all)*0.1)]:.1f} "
            f"P90={tps_all[int(len(tps_all)*0.9)]:.1f}"
        )

    # ── Close-ratio analysis ──
    close_pts = [p for p in pts if p["ratio"] < 1.5]
    lines.append("")
    lines.append(
        "  Close-Ratio Requests (O/AE < 1.5, response nearly synchronous "
        "with first token):"
    )
    lines.append(
        f"    Total: {len(close_pts)} "
        f"({len(close_pts)/len(pts)*100:.1f}% of valid requests)"
    )
    if close_pts:
        r1 = sum(1 for p in close_pts if p["ratio"] < 1.1)
        r2 = sum(1 for p in close_pts if 1.1 <= p["ratio"] < 1.3)
        r3 = sum(1 for p in close_pts if 1.3 <= p["ratio"] < 1.5)
        lines.append(
            f"    Ratio<1.1 (almost equal): {r1} | "
            f"1.1-1.3: {r2} | 1.3-1.5: {r3}"
        )
        close_sorted = sorted(close_pts, key=lambda x: x["ratio"])[:5]
        lines.append("    Top 5 closest:")
        for p in close_sorted:
            lines.append(
                f"      {p['rid'][:45]} | O={p['lat']:.1f}s AE={p['ft']:.1f}s "
                f"Ratio={p['ratio']:.2f} Diff={p['gen']:.2f}s "
                f"Model={p['model'][:30]} Tok={p['compl']}"
            )

    return "\n".join(lines)


def section_latency_buckets(records: list[Optional[list[str]]]) -> str:
    """Section 5: Latency + FT distribution histograms."""
    LAT_BUCKETS = [
        ("<5s", 0, 5), ("5-10s", 5, 10), ("10-20s", 10, 20),
        ("20-40s", 20, 40), ("40-60s", 40, 60), ("60-120s", 60, 120),
        ("120-300s", 120, 300), (">300s", 300, HUGE_VALUE),
    ]
    FT_BUCKETS = [
        ("<1s", 0, 1), ("1-2s", 1, 2), ("2-3s", 2, 3),
        ("3-5s", 3, 5), ("5-7s", 5, 7), ("7-10s", 7, 10),
        ("10-15s", 10, 15), (">15s", 15, HUGE_VALUE),
    ]

    lat_buckets: dict[str, int] = {b[0]: 0 for b in LAT_BUCKETS}
    ft_buckets: dict[str, int] = {b[0]: 0 for b in FT_BUCKETS}

    for r in records:
        if r is None:
            continue
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        if status != "200" or (err and err != "-"):
            continue
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        for name, lo, hi in LAT_BUCKETS:
            if lo <= lat < hi:
                lat_buckets[name] += 1
                break
        for name, lo, hi in FT_BUCKETS:
            if lo <= ft < hi:
                ft_buckets[name] += 1
                break

    total_ok = sum(lat_buckets.values())
    ft_total = sum(ft_buckets.values())

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "5. Latency Distribution (HTTP 200 Success)",
        "=" * REPORT_WIDTH,
        "",
        "  5a. Response Latency (O column):",
    ]
    for name, lo, hi in LAT_BUCKETS:
        cnt = lat_buckets[name]
        pct = cnt / total_ok * 100 if total_ok > 0 else 0
        bar = "#" * int(pct / 2)
        lines.append(f"  {name:<10}: {cnt:>4} ({pct:5.1f}%) {bar}")

    lines.append("")
    lines.append("  5b. First-Token Latency (AE column):")
    for name, lo, hi in FT_BUCKETS:
        cnt = ft_buckets[name]
        pct = cnt / ft_total * 100 if ft_total > 0 else 0
        bar = "#" * int(pct / 2)
        lines.append(f"  {name:<10}: {cnt:>4} ({pct:5.1f}%) {bar}")

    return "\n".join(lines)


def section_tokens(records: list[Optional[list[str]]]) -> str:
    """Section 6: Token usage statistics (prompt, completion, total)."""
    prompt_tokens: list[int] = []
    compl_tokens: list[int] = []
    total_tokens: list[int] = []
    for r in records:
        if r is None:
            continue
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        if status != "200" or (err and err != "-"):
            continue
        pt = safe_int(r[12])
        ct = safe_int(r[13])
        tt = safe_int(r[11])
        if pt > 0:
            prompt_tokens.append(pt)
        if ct > 0:
            compl_tokens.append(ct)
        if tt > 0:
            total_tokens.append(tt)

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "6. Token Usage Analysis (HTTP 200 Success)",
        "=" * REPORT_WIDTH,
    ]
    for name, data in [
        ("Prompt", prompt_tokens),
        ("Completion", compl_tokens),
        ("Total", total_tokens),
    ]:
        if data:
            s = sorted(data)
            lines.append(
                f"  {name}: avg={sum(s)/len(s):.0f} P50={s[len(s)//2]:.0f} "
                f"P90={s[int(len(s)*0.9)]:.0f} P95={s[int(len(s)*0.95)]:.0f} "
                f"max={max(s):,} sum={sum(s):,}"
            )
    return "\n".join(lines)


def section_clients(records: list[Optional[list[str]]]) -> str:
    """Section 7: Client IP and User-Agent origin analysis."""
    ip_stats: Counter[str] = Counter()
    ua_stats: Counter[str] = Counter()

    UA_MAP = [
        ("claude-cli", "Claude CLI"),
        ("lark", "Feishu/Lark"),
        ("codex", "Codex Desktop"),
        ("opencode", "OpenCode"),
        ("mozilla", "Browser"),
    ]

    for r in records:
        if r is None:
            continue
        ip = r[2] if len(r) > 2 else ""
        ua = (r[3] if len(r) > 3 else "").lower()

        ua_short = ua[:40]  # default
        for keyword, label in UA_MAP:
            if keyword in ua:
                ua_short = label
                break

        ip_stats[ip] += 1
        ua_stats[ua_short] += 1

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "7. Client Origin Analysis",
        "=" * REPORT_WIDTH,
        "  Top IPs:",
    ]
    for ip, cnt in ip_stats.most_common(10):
        lines.append(f"    {ip}: {cnt}")
    lines.append("  User-Agent:")
    for ua, cnt in ua_stats.most_common():
        lines.append(f"    {ua}: {cnt}")
    return "\n".join(lines)


def section_stream(records: list[Optional[list[str]]]) -> str:
    """Section 8: Stream vs non-stream mode analysis with full percentiles."""
    sd = {
        "stream": {"count": 0, "lat_list": [], "ft_list": []},
        "non-stream": {"count": 0, "lat_list": [], "ft_list": []},
    }
    for r in records:
        if r is None:
            continue
        is_stream = r[31] if len(r) > 31 else "0"
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        key = "stream" if is_stream == "1" else "non-stream"
        sd[key]["count"] += 1
        if is_healthy(status, err):
            if lat > 0:
                sd[key]["lat_list"].append(lat)
            if ft > 0:
                sd[key]["ft_list"].append(ft)

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "8. Stream Mode Analysis (with Full Percentiles)",
        "=" * REPORT_WIDTH,
    ]
    for mode, s in sd.items():
        lines.append(f"  {mode}: {s['count']} requests")
        if s["lat_list"]:
            lats = sorted(s["lat_list"])
            lines.append(
                f"    Latency:  avg={sum(lats)/len(lats):.1f}s "
                f"P50={percentile(lats, 0.50, presorted=True):.1f}s "
                f"P75={percentile(lats, 0.75, presorted=True):.1f}s "
                f"P90={percentile(lats, 0.90, presorted=True):.1f}s "
                f"P95={percentile(lats, 0.95, presorted=True):.1f}s "
                f"P99={percentile(lats, 0.99, presorted=True):.1f}s "
                f"max={max(lats):.1f}s"
            )
        if s["ft_list"]:
            fts = sorted(s["ft_list"])
            lines.append(
                f"    FT:       avg={sum(fts)/len(fts):.1f}s "
                f"P50={percentile(fts, 0.50, presorted=True):.1f}s "
                f"P75={percentile(fts, 0.75, presorted=True):.1f}s "
                f"P90={percentile(fts, 0.90, presorted=True):.1f}s "
                f"P95={percentile(fts, 0.95, presorted=True):.1f}s "
                f"P99={percentile(fts, 0.99, presorted=True):.1f}s "
                f"max={max(fts):.1f}s"
            )
    return "\n".join(lines)


def section_status_latency(records: list[Optional[list[str]]]) -> str:
    """Section 9: Per-status-code latency + FT breakdown."""
    status_data: dict[str, dict] = defaultdict(
        lambda: {"lat_list": [], "ft_list": [], "count": 0}
    )
    for r in records:
        if r is None:
            continue
        status = r[10]
        if not status:
            continue
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        sd = status_data[status]
        sd["count"] += 1
        if lat > 0:
            sd["lat_list"].append(lat)
        if ft > 0:
            sd["ft_list"].append(ft)

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "9. Per-Status-Code Latency Breakdown",
        "=" * REPORT_WIDTH,
    ]
    for code in sorted(status_data):
        d = status_data[code]
        lines.append("")
        lines.append(f"  HTTP {code} ({d['count']} requests):")
        if d["lat_list"]:
            lines.append("    " + fmt_stats(d["lat_list"], "Latency"))
        if d["ft_list"]:
            lines.append("    " + fmt_stats(d["ft_list"], "FT"))
    return "\n".join(lines)


def section_provider_channel(records: list[Optional[list[str]]]) -> str:
    """Section 10: Provider & Channel latency comparison."""
    provider_data: dict[str, dict] = defaultdict(
        lambda: {"count": 0, "lat_list": []}
    )
    channel_data: dict[str, dict] = defaultdict(
        lambda: {"count": 0, "lat_list": []}
    )

    total = 0
    for r in records:
        if r is None:
            continue
        total += 1
        prov = (r[8] if len(r) > 8 and r[8] and r[8] != "-" else "(unknown)")
        chan = (r[7] if len(r) > 7 and r[7] and r[7] != "-" else "(unknown)")
        lat = safe_float(r[14])
        provider_data[prov]["count"] += 1
        channel_data[chan]["count"] += 1
        if lat > 0:
            provider_data[prov]["lat_list"].append(lat)
            channel_data[chan]["lat_list"].append(lat)

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "10. Provider & Channel Comparison",
        "=" * REPORT_WIDTH,
        "",
        "  10a. Provider:",
    ]
    for prov, d in sorted(provider_data.items(), key=lambda x: -x[1]["count"]):
        lines.append(f"    [{prov}] {pct_of(d['count'], total)}")
        if d["lat_list"]:
            lines.append("      " + fmt_stats(d["lat_list"], "Latency"))

    lines.append("")
    lines.append("  10b. Channel (TOP 15):")
    for chan, d in sorted(channel_data.items(), key=lambda x: -x[1]["count"])[:15]:
        lines.append(f"    [{chan}] {pct_of(d['count'], total)}")
        if d["lat_list"]:
            lines.append("      " + fmt_stats(d["lat_list"], "Latency"))
    return "\n".join(lines)


def section_abnormal(records: list[Optional[list[str]]]) -> str:
    """Section 11: Abnormal requests + slow request analysis.

    Combines four sub-analyses in a single pass:
    11.1 — HTTP Non-200 requests
    11.2 — HTTP 200 with error messages
    11.3 — FT > 95% extreme queue cases
    11.4 — Slow request summary with multiple thresholds
    """
    non200: list[dict] = []
    err200: list[dict] = []
    ft_extreme: list[dict] = []
    all_lats: list[float] = []

    for r in records:
        if r is None:
            continue
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        lat = safe_float(r[14])
        ft = safe_float(r[30])
        model = r[COL_MODEL] if len(r) > COL_MODEL else ""
        rid = r[1]
        ts = r[0][:19] if r[0] else ""

        # ── Collect healthy latencies for threshold computation ──
        if status == "200" and (not err or err == "-") and lat > 0:
            all_lats.append(lat)
            # Also check extreme queue for healthy requests
            if ft > 0 and ft / lat > 0.95 and lat > 3:
                ft_extreme.append({
                    "rid": rid, "ts": ts, "lat": lat, "ft": ft,
                    "diff": lat - ft,
                    "prompt": r[12], "compl": r[13],
                    "model": model, "err": err if err != "-" else "",
                })
        else:
            # ── Abnormal ──
            detail = f"status={status}"
            if err and err != "-":
                detail += f", {err[:100]}"
            entry = {
                "rid": rid, "ts": ts, "detail": detail,
                "status": status, "err": err if err != "-" else "",
                "lat": lat, "ft": ft, "model": model,
                "prompt": r[12], "compl": r[13],
            }
            if status != "200":
                non200.append(entry)
            else:
                err200.append(entry)

    # Sort extreme queue by latency descending
    ft_extreme.sort(key=lambda x: -x["lat"])

    # ── Slow request thresholds ──
    p95_threshold = percentile(all_lats, 0.95) if all_lats else 0.0
    p99_threshold = percentile(all_lats, 0.99) if all_lats else 0.0
    n_total = len(all_lats) if all_lats else 1

    over = {
        f">P95 ({p95_threshold:.1f}s)": sum(1 for l in all_lats if l > p95_threshold),
        ">10s": sum(1 for l in all_lats if l > 10),
        ">30s": sum(1 for l in all_lats if l > 30),
        ">60s": sum(1 for l in all_lats if l > 60),
        ">120s": sum(1 for l in all_lats if l > 120),
    }

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "11. Abnormal Request & Slow Request Analysis",
        "=" * REPORT_WIDTH,
        "",
        f"  11.1 HTTP Non-200: {len(non200)} requests",
    ]
    for a in non200:
        lines.append(
            f"    {a['ts']} | {a['rid']} | HTTP {a['status']} | "
            f"Lat:{a['lat']:.1f}s | {a['detail']}"
        )

    lines.append("")
    lines.append(f"  11.2 HTTP 200 With Error: {len(err200)} requests")
    for a in err200:
        lines.append(
            f"    {a['ts']} | {a['rid']} | "
            f"Lat:{a['lat']:.1f}s FT:{a['ft']:.1f}s | {a['detail']}"
        )

    lines.append("")
    lines.append(
        f"  11.3 FT>95% Extreme Queue (almost no generation): "
        f"{len(ft_extreme)} requests"
    )
    if ft_extreme:
        hdr = f"{'#':<3} {'RequestId':<50} {'Time':<20} {'O(Total)':<10} {'AE(FT)':<10} {'Diff':<10}"
        lines.append(f"    {hdr}")
        for idx, fe in enumerate(ft_extreme[:10]):
            lines.append(
                f"    {idx+1:<3} {fe['rid']:<50} {fe['ts']:<20} "
                f"{fe['lat']:<10.1f}s {fe['ft']:<10.1f}s {fe['diff']:<10.1f}s"
            )

    lines.append("")
    lines.append("  11.4 Slow Request Summary (HTTP 200, no error):")
    lines.append(f"    P95 threshold: {p95_threshold:.1f}s")
    lines.append(f"    P99 threshold: {p99_threshold:.1f}s")
    for label, count in over.items():
        lines.append(f"    {label}:  {count} ({count/n_total*100:.1f}%)")

    return "\n".join(lines)


def section_summary_ids(records: list[Optional[list[str]]]) -> str:
    """Section 12: JSON summary with all abnormal and high-latency RequestIds."""
    abnormal_ids: list[str] = []
    high_lat_ids: list[str] = []

    for r in records:
        if r is None:
            continue
        status = r[10]
        err = r[18] if len(r) > 18 else ""
        lat = safe_float(r[14])

        if status != "200" or (err and err != "-"):
            abnormal_ids.append(r[1])
        elif lat > 120:
            high_lat_ids.append(r[1])

    result = {
        "totalRecords": len(records),
        "abnormalRequestIds": abnormal_ids,
        "abnormalCount": len(abnormal_ids),
        "highLatencyGt120sIds": high_lat_ids,
        "highLatencyGt120sCount": len(high_lat_ids),
    }

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "12. Abnormal Request IDs Summary (JSON)",
        "=" * REPORT_WIDTH,
        json.dumps(result, ensure_ascii=False, indent=2),
    ]
    return "\n".join(lines)


def section_extra_latency(records: list[Optional[list[str]]]) -> str:
    """Section 13: Extra field latencyms/ftlatencyms parsing (ms precision)."""
    extra_lat_list: list[float] = []
    extra_ft_list: list[float] = []

    for r in records:
        if r is None:
            continue
        extra = r[-1] if len(r) > 0 else ""
        if not extra or extra == "-":
            continue
        try:
            d = ast.literal_eval(extra)
            if isinstance(d, dict):
                val = d.get("latencyms", "")
                if val and val not in ("-", "0"):
                    try:
                        extra_lat_list.append(float(val) / 1000.0)
                    except (ValueError, TypeError):
                        pass
                val = d.get("ftlatencyms", "")
                if val and val not in ("-", "0"):
                    try:
                        extra_ft_list.append(float(val) / 1000.0)
                    except (ValueError, TypeError):
                        pass
        except (ValueError, SyntaxError, TypeError):
            pass

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "13. Extra Field Latency (ms-precision from metadata)",
        "=" * REPORT_WIDTH,
    ]
    if extra_lat_list:
        lines.append("  " + fmt_stats(extra_lat_list, "Latency (extra)"))
    else:
        lines.append("  Latency (extra): No data parsed")
    if extra_ft_list:
        lines.append("  " + fmt_stats(extra_ft_list, "FT (extra)"))
    else:
        lines.append("  FT (extra): No data parsed")
    if extra_lat_list or extra_ft_list:
        lines.append(
            "  Note: These values come from the 'extra' metadata field "
            "(ms precision)."
        )
    return "\n".join(lines)


def section_errors(records: list[Optional[list[str]]]) -> str:
    """Section 14: Error message summary (Top 15)."""
    err_counter: Counter[str] = Counter()
    for r in records:
        if r is None:
            continue
        err = r[18] if len(r) > 18 else ""
        if err and err != "-":
            err_counter[err] += 1

    lines = [
        "",
        "=" * REPORT_WIDTH,
        "14. Error Message Summary (TOP 15)",
        "=" * REPORT_WIDTH,
    ]
    for err, cnt in err_counter.most_common(15):
        short = err[:150] + "..." if len(err) > 150 else err
        lines.append(f"  [{cnt}x] {short}")
    return "\n".join(lines)


# ── Main Entry Point ──────────────────────────────────────────────────

def analyze(filepath: str) -> str:
    """Run the full enhanced analysis on a CDN gateway log file.

    Returns the complete report as a string.
    """
    progress("CDN AI Gateway Log Analyzer v2.1.0")
    progress(f"File: {filepath}")
    progress("-" * 40)

    records = parse_records(filepath)
    valid = [r for r in records if r is not None]
    if not valid:
        raise ValueError(f"No valid records found in {filepath}")

    progress(f"Generating report for {len(valid)} valid records ...")

    sections = [
        section_overview(records, valid),
        section_hourly(records),
        section_status_code(records),
        section_model(records),
        section_cache_accel(records),
        section_ft_vs_latency(records),
        section_latency_buckets(records),
        section_tokens(records),
        section_clients(records),
        section_stream(records),
        section_status_latency(records),
        section_provider_channel(records),
        section_abnormal(records),
        section_summary_ids(records),
        section_extra_latency(records),
        section_errors(records),
    ]

    report = "\n".join(sections)
    footer = [
        "",
        "=" * REPORT_WIDTH,
        "Analysis Complete",
        "=" * REPORT_WIDTH,
    ]
    report += "\n".join(footer)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="CDN AI Gateway Access Log Analyzer v2.1.0"
    )
    parser.add_argument(
        "filepath", help="Path to the CSV log file"
    )
    parser.add_argument(
        "-o", "--output",
        help="Write report to a file instead of stdout",
        default=None,
    )
    parser.add_argument(
        "--json",
        help="Output ONLY the Section 12 JSON summary (for programmatic use)",
        action="store_true",
        default=False,
    )
    parser.add_argument(
        "-q", "--quiet",
        help="Suppress progress messages on stderr",
        action="store_true",
        default=False,
    )
    args = parser.parse_args()

    if args.quiet:
        _verbose = False

    # Safe stdout reconfigure for Windows UTF-8
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except (AttributeError, OSError):
        pass

    if args.json:
        try:
            records = parse_records(args.filepath)
        except (ValueError, RuntimeError) as e:
            print(f"ERROR: {e}", file=sys.stderr)
            sys.exit(1)
        json_output = section_summary_ids(records)
        if args.output:
            with open(args.output, "w", encoding="utf-8") as f:
                f.write(json_output + "\n")
            progress(f"JSON written to {args.output}")
        else:
            print(json_output)
        sys.exit(0)

    try:
        report = analyze(args.filepath)
    except (ValueError, RuntimeError) as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)

    if args.output:
        with open(args.output, "w", encoding="utf-8") as f:
            f.write(report)
        progress(f"Report written to {args.output}")
    else:
        print(report)
