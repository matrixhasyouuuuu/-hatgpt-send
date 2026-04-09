#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  scripts/child_status.sh --run-dir DIR [--json]
  scripts/child_status.sh --status-json FILE [--json]

Options:
  --run-dir DIR        Child run directory (contains pid/status/exit/result files)
  --status-json FILE   Explicit monitor status json path
  --stale-sec N        Threshold for stale progress hints (default: 60)
  --json               Print compact JSON instead of KEY=VALUE lines
  -h, --help
USAGE
}

RUN_DIR=""
STATUS_JSON=""
OUTPUT_JSON=0
STALE_SEC=60

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-dir) RUN_DIR="${2:-}"; shift 2 ;;
    --status-json) STATUS_JSON="${2:-}"; shift 2 ;;
    --stale-sec) STALE_SEC="${2:-}"; shift 2 ;;
    --json) OUTPUT_JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -n "$RUN_DIR" && -n "$STATUS_JSON" ]]; then
  echo "Use either --run-dir or --status-json, not both." >&2
  exit 2
fi
if [[ -z "$RUN_DIR" && -z "$STATUS_JSON" ]]; then
  usage >&2
  exit 2
fi
if [[ ! "$STALE_SEC" =~ ^[0-9]+$ ]] || (( STALE_SEC < 1 )); then
  echo "--stale-sec must be a positive integer." >&2
  exit 2
fi

if [[ -n "$RUN_DIR" ]]; then
  if [[ ! -d "$RUN_DIR" ]]; then
    echo "run dir not found: $RUN_DIR" >&2
    exit 2
  fi
  if [[ -z "$STATUS_JSON" ]]; then
    found_json="$(find "$RUN_DIR" -maxdepth 1 -name '*.monitor.status.json' | sort | head -n 1 || true)"
    STATUS_JSON="${found_json:-}"
  fi
fi

python3 - "$RUN_DIR" "$STATUS_JSON" "$OUTPUT_JSON" "$STALE_SEC" <<'PY'
import json
import os
import pathlib
import sys
import time

run_dir_arg = (sys.argv[1] or "").strip()
status_json_arg = (sys.argv[2] or "").strip()
output_json = sys.argv[3] == "1"
stale_sec = max(1, int(sys.argv[4]))

run_dir = pathlib.Path(run_dir_arg) if run_dir_arg else None
status_json_path = pathlib.Path(status_json_arg) if status_json_arg else None

def read_text(path: pathlib.Path) -> str:
    try:
        return path.read_text(encoding="utf-8")
    except Exception:
        return ""

def last_line(path: pathlib.Path) -> str:
    text = read_text(path)
    if not text:
        return ""
    lines = [line for line in text.splitlines() if line.strip()]
    return lines[-1] if lines else ""

def log_commentary_tail(path: pathlib.Path | None) -> str:
    if path is None or not path.is_file():
        return ""
    lines = read_text(path).splitlines()
    if not lines:
        return ""

    def clean_block(block_lines: list[str]) -> str:
        cleaned: list[str] = []
        for raw in block_lines:
            line = raw.strip()
            if not line:
                continue
            if line in {"exec", "user", "assistant"}:
                break
            if line.startswith("/bin/bash -lc") or line.startswith("Chunk ID:") or line.startswith("Wall time:"):
                break
            if line.startswith("Process exited with code") or line.startswith("Original token count:"):
                break
            if line.startswith("Output:") or line.startswith("Total output lines:") or line.startswith("Plan update"):
                break
            cleaned.append(line)
        return " ".join(cleaned)

    for idx in range(len(lines) - 1, -1, -1):
        if lines[idx].strip() != "codex":
            continue
        block = clean_block(lines[idx + 1 :])
        if block:
            return block

    if len(lines) > 3:
        return ""

    for raw in reversed(lines):
        line = raw.strip()
        if not line or line in {"codex", "exec", "user", "assistant"}:
            continue
        if line.startswith("/bin/bash -lc") or line.startswith("Chunk ID:") or line.startswith("Wall time:"):
            continue
        if line.startswith("Process exited with code") or line.startswith("Original token count:"):
            continue
        if line.startswith("Output:") or line.startswith("Total output lines:") or line.startswith("Plan update"):
            continue
        return line
    return ""

def parse_result_json(path: pathlib.Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {}

def path_mtime(path: pathlib.Path | None) -> int | None:
    if path is None:
        return None
    try:
        return int(path.stat().st_mtime)
    except Exception:
        return None

def sane_epoch(value) -> int | None:
    try:
        epoch = int(value)
    except Exception:
        return None
    if epoch <= 0:
        return None
    if epoch > int(time.time()) + 300:
        return None
    return epoch

def fmt_rel_age(ts: int | None) -> str | None:
    if ts is None:
        return None
    try:
        ts_i = int(ts)
    except Exception:
        return None
    if ts_i <= 0:
        return None
    delta = max(0, int(time.time()) - ts_i)
    if delta < 60:
        return f"{delta}s"
    if delta < 3600:
        return f"{delta // 60}m"
    if delta < 86400:
        return f"{delta // 3600}h"
    return f"{delta // 86400}d"

def tail_hash(text: str) -> str:
    import hashlib
    raw = (text or "").strip()
    if not raw:
        return "none"
    return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:8]

def find_first(path: pathlib.Path, pattern: str, exclude_suffixes: tuple[str, ...] = ()) -> pathlib.Path | None:
    matches = sorted(path.glob(pattern))
    if exclude_suffixes:
        matches = [match for match in matches if not any(match.name.endswith(suffix) for suffix in exclude_suffixes)]
    return matches[0] if matches else None

def preferred_child_log(run_dir: pathlib.Path, run_id: str, explicit: pathlib.Path | None = None) -> pathlib.Path:
    if explicit and explicit.is_file():
        return explicit
    preferred = run_dir / f"{run_id}.log"
    if preferred.is_file():
        return preferred
    return find_first(run_dir, "*.log", exclude_suffixes=(".monitor.log",)) or preferred

def preferred_monitor_log(run_dir: pathlib.Path, run_id: str, explicit: pathlib.Path | None = None) -> pathlib.Path:
    if explicit and explicit.is_file():
        return explicit
    preferred = run_dir / f"{run_id}.monitor.log"
    if preferred.is_file():
        return preferred
    return find_first(run_dir, "*.monitor.log") or preferred

def activity_source_priority(source: str) -> int:
    return {
        "last": 0,
        "status": 1,
        "log": 2,
        "monitor": 3,
    }.get(str(source or ""), 99)

def choose_activity(candidates: list[dict]) -> tuple[str, str, str, int | None]:
    best = None
    best_epoch = None
    best_priority = 10**9
    for candidate in candidates:
        text = str(candidate.get("text") or "")
        if not text.strip():
            continue
        source = str(candidate.get("source") or "")
        epoch = candidate.get("epoch")
        try:
            epoch = int(epoch) if epoch is not None else None
        except Exception:
            epoch = None
        priority = activity_source_priority(source)
        if best is None:
            best = {"source": source, "text": text}
            best_epoch = epoch
            best_priority = priority
            continue
        if epoch is not None:
            if best_epoch is None or epoch > best_epoch or (epoch == best_epoch and priority < best_priority):
                best = {"source": source, "text": text}
                best_epoch = epoch
                best_priority = priority
            continue
        if best_epoch is None and priority < best_priority:
            best = {"source": source, "text": text}
            best_priority = priority
    if best is None:
        return "none", "", "none", None
    return str(best["source"]), str(best["text"]), tail_hash(str(best["text"])), best_epoch

def monitor_activity_tail(*parts: str) -> str:
    cleaned = [str(part).strip() for part in parts if str(part).strip()]
    return " ".join(cleaned)

DEFAULT_STALE_SEC = 60
TERMINAL_STATES = {"done_ok", "done_fail"}

def normalize_token(value) -> str:
    return str(value or "").strip().lower()

def has_text(*parts) -> bool:
    return any(str(part or "").strip() for part in parts)

def coerce_bool(value) -> bool | None:
    if isinstance(value, bool):
        return value
    if value in (None, ""):
        return None
    token = normalize_token(value)
    if token in {"1", "true", "yes"}:
        return True
    if token in {"0", "false", "no"}:
        return False
    return None

def probe_pid_alive(pid_value) -> bool | None:
    try:
        pid_int = int(pid_value)
    except Exception:
        return None
    if pid_int <= 0:
        return None
    try:
        os.kill(pid_int, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False

def classify_terminal_state(exit_code, result_exit, result_status) -> tuple[str | None, str]:
    if result_status not in (None, ""):
        return ("done_ok" if str(result_status) == "OK" else "done_fail"), "result_status"
    if result_exit not in (None, ""):
        if isinstance(result_exit, int) or str(result_exit).lstrip("-").isdigit():
            terminal_exit = int(result_exit)
            return ("done_ok" if terminal_exit == 0 else "done_fail"), "result_exit"
        return "done_fail", "result_exit"
    if exit_code not in (None, ""):
        if isinstance(exit_code, int) or str(exit_code).lstrip("-").isdigit():
            terminal_exit = int(exit_code)
            return ("done_ok" if terminal_exit == 0 else "done_fail"), "exit_code"
        return "done_fail", "exit_code"
    return None, ""

def monitor_implies_running(state: str, event: str, reason: str, alive: bool | None) -> bool:
    state_norm = normalize_token(state)
    event_norm = normalize_token(event)
    reason_norm = normalize_token(reason)
    if alive is False:
        return False
    if alive is True:
        return True
    if state_norm in {"running", "starting"}:
        return True
    if reason_norm == "pid_alive":
        return True
    return event_norm in {"heartbeat", "status", "start"} and "pid_not_alive" not in reason_norm

def monitor_implies_orphaned(state: str, event: str, reason: str) -> bool:
    state_norm = normalize_token(state)
    event_norm = normalize_token(event)
    reason_norm = normalize_token(reason)
    return state_norm == "orphaned" or event_norm == "pid_not_alive" or "pid_not_alive" in reason_norm

def is_inflight_state(state: str) -> bool:
    return normalize_token(state) not in TERMINAL_STATES

def age_sec(epoch: int | None) -> int | None:
    if epoch is None:
        return None
    return max(0, int(time.time()) - int(epoch))

def is_stale(state: str, epoch: int | None, stale_sec: int = DEFAULT_STALE_SEC) -> bool:
    if not is_inflight_state(state):
        return False
    if epoch is None:
        return True
    return age_sec(epoch) >= max(1, stale_sec)

def classify_state(
    monitor_state: str,
    event: str,
    reason: str,
    pid,
    alive: bool | None,
    exit_code,
    result_exit,
    result_status,
    has_artifacts: bool,
) -> tuple[str, str]:
    terminal_state, precedence_source = classify_terminal_state(exit_code, result_exit, result_status)
    if terminal_state:
        return terminal_state, precedence_source
    if pid not in (None, ""):
        if alive is True:
            return "running", "pid"
        return "orphaned", "pid"
    if monitor_implies_running(monitor_state, event, reason, alive):
        return "running", "monitor"
    if monitor_implies_orphaned(monitor_state, event, reason):
        return "orphaned", "monitor"
    monitor_state_norm = normalize_token(monitor_state)
    if monitor_state_norm:
        return monitor_state_norm, "monitor"
    if has_artifacts:
        return "pending", "stale_artifacts"
    return "pending", "none"

def classify_hint_and_action(
    state: str,
    precedence_source: str,
    has_result_artifacts: bool,
    has_report_artifacts: bool,
    live_stale: bool,
    progress_stale: bool,
    activity_stale: bool,
) -> tuple[str, str]:
    if state in TERMINAL_STATES:
        return "done", "inspect_result" if has_result_artifacts else "inspect_report"
    if state == "orphaned":
        return "orphaned", "inspect_orphan"
    if state == "running":
        if precedence_source == "pid":
            if progress_stale:
                return "slow_active", "wait_slow_active"
            return "active", "continue"
        if precedence_source == "monitor":
            if not live_stale and progress_stale:
                return "slow_active", "wait_slow_active"
            if live_stale and progress_stale:
                return "stuck", "inspect_report" if has_report_artifacts else "relaunch_narrower_task"
            return "active", "continue"
        if precedence_source == "stale_artifacts" or activity_stale:
            return "stuck", "inspect_report" if has_report_artifacts else "relaunch_narrower_task"
        return "active", "continue"
    if state == "starting":
        return ("active", "continue") if not live_stale else ("stuck", "inspect_report")
    if state in {"pending", "unknown", "timeout"}:
        if precedence_source == "stale_artifacts" or activity_stale:
            return "stuck", "inspect_report" if has_report_artifacts else "relaunch_narrower_task"
        return "pending", "continue"
    return "stuck", "inspect_report" if has_report_artifacts else "relaunch_narrower_task"

payload = {}
if status_json_path and status_json_path.is_file():
    try:
        payload = json.loads(status_json_path.read_text(encoding="utf-8"))
    except Exception:
        payload = {}

paths = payload.get("paths") if isinstance(payload.get("paths"), dict) else {}
if run_dir and not paths:
    status_file = next(iter(sorted(run_dir.glob("*.status.log"))), None)
    exit_file = next(iter(sorted(run_dir.glob("*.exit"))), None)
    pid_file = next(iter(sorted(run_dir.glob("*.pid"))), None)
    last_file = next(iter(sorted(run_dir.glob("*.last.txt"))), None)
    result_json = run_dir / "child_result.json"
    run_id_hint = status_file.name[:-11] if status_file and status_file.name.endswith(".status.log") else run_dir.name
    log_file = preferred_child_log(run_dir, run_id_hint)
    monitor_log = preferred_monitor_log(run_dir, run_id_hint)
    paths = {
        "status_file": str(status_file) if status_file else "",
        "exit_file": str(exit_file) if exit_file else "",
        "pid_file": str(pid_file) if pid_file else "",
        "last_file": str(last_file) if last_file else "",
        "result_json": str(result_json) if result_json.exists() else "",
        "log_file": str(log_file) if log_file else "",
        "monitor_log": str(monitor_log) if monitor_log else "",
    }

status_file = pathlib.Path(paths.get("status_file") or "") if paths.get("status_file") else None
exit_file = pathlib.Path(paths.get("exit_file") or "") if paths.get("exit_file") else None
pid_file = pathlib.Path(paths.get("pid_file") or "") if paths.get("pid_file") else None
last_file = pathlib.Path(paths.get("last_file") or "") if paths.get("last_file") else None
result_json_path = pathlib.Path(paths.get("result_json") or "") if paths.get("result_json") else None

run_id = str(payload.get("run_id") or "")
if not run_id and status_file:
    name = status_file.name
    if name.endswith(".status.log"):
        run_id = name[:-11]
if not run_id and run_dir:
    run_id = run_dir.name

if run_dir:
    log_file = preferred_child_log(run_dir, run_id or run_dir.name, pathlib.Path(paths.get("log_file")) if paths.get("log_file") else None)
    monitor_log = preferred_monitor_log(run_dir, run_id or run_dir.name, pathlib.Path(paths.get("monitor_log")) if paths.get("monitor_log") else None)
else:
    log_file = pathlib.Path(paths.get("log_file") or "") if paths.get("log_file") else None
    monitor_log = pathlib.Path(paths.get("monitor_log") or "") if paths.get("monitor_log") else None

monitor_state = str(payload.get("state") or "")
event = str(payload.get("event") or "")
reason = str(payload.get("reason") or "")
payload_alive = coerce_bool(payload.get("alive")) if "alive" in payload else None
pid = payload.get("pid")
exit_code = payload.get("exit_code")
result_status = payload.get("result_status")
result_exit = payload.get("result_exit")
status_tail = str(payload.get("status_tail") or "")
last_tail = str(payload.get("last_tail") or "")

if pid is None and pid_file and pid_file.exists():
    raw_pid = read_text(pid_file).strip()
    pid = int(raw_pid) if raw_pid.isdigit() else (raw_pid or None)
pid_alive = probe_pid_alive(pid)
alive = pid_alive if pid_alive is not None else payload_alive
if exit_code is None and exit_file and exit_file.exists():
    raw_exit = read_text(exit_file).strip()
    exit_code = int(raw_exit) if raw_exit and raw_exit.lstrip("-").isdigit() else (raw_exit or None)
if not status_tail and status_file and status_file.exists():
    status_tail = last_line(status_file)
if not last_tail and last_file and last_file.exists():
    last_tail = last_line(last_file)
if result_json_path and result_json_path.exists():
    result_obj = parse_result_json(result_json_path)
    if result_status in (None, ""):
        result_status = result_obj.get("status")
    if result_exit in (None, ""):
        result_exit = result_obj.get("exit_code")
else:
    result_obj = {}

log_tail = last_line(log_file) if log_file else ""
commentary_tail = log_commentary_tail(log_file)
monitor_tail = last_line(monitor_log) if monitor_log else ""
state, precedence_source = classify_state(
    monitor_state=monitor_state,
    event=event,
    reason=reason,
    pid=pid,
    alive=alive,
    exit_code=exit_code,
    result_exit=result_exit,
    result_status=result_status,
    has_artifacts=has_text(status_tail, last_tail, log_tail),
)
monitor_updated_epoch = sane_epoch(payload.get("updated_at_epoch"))
monitor_epoch = max(
    [
        x
        for x in [
            path_mtime(monitor_log),
            path_mtime(status_json_path),
            monitor_updated_epoch,
        ]
        if x is not None
    ],
    default=None,
)
if not monitor_tail:
    monitor_tail = monitor_activity_tail(
        f"event={event}" if event else "",
        f"reason={reason}" if reason else "",
    )
progress_log_text = commentary_tail or log_tail
progress_log_epoch = path_mtime(log_file)
if commentary_tail and commentary_tail != log_tail:
    progress_log_epoch = None
progress_source, progress_tail, progress_hash, progress_epoch = choose_activity([
    {"source": "last", "text": last_tail, "epoch": path_mtime(last_file)},
    {"source": "status", "text": status_tail, "epoch": path_mtime(status_file)},
    {"source": "log", "text": progress_log_text, "epoch": progress_log_epoch},
])
live_source, live_tail, live_hash, live_epoch = choose_activity([
    {"source": "monitor", "text": monitor_tail, "epoch": monitor_epoch},
])
if live_source == "none":
    live_source, live_tail, live_hash, live_epoch = choose_activity([
        {"source": "last", "text": last_tail, "epoch": path_mtime(last_file)},
        {"source": "status", "text": status_tail, "epoch": path_mtime(status_file)},
        {"source": "log", "text": progress_log_text, "epoch": progress_log_epoch},
    ])
activity_candidates = [
    {"source": "last", "text": last_tail, "epoch": path_mtime(last_file)},
    {"source": "status", "text": status_tail, "epoch": path_mtime(status_file)},
    {"source": "log", "text": log_tail, "epoch": path_mtime(log_file)},
]
if is_inflight_state(state):
    activity_candidates.append({"source": "monitor", "text": monitor_tail, "epoch": monitor_epoch})
activity_source, activity_tail, activity_hash, activity_epoch = choose_activity(activity_candidates)
activity_age = fmt_rel_age(activity_epoch)
activity_age_sec = age_sec(activity_epoch)
live_age = fmt_rel_age(live_epoch)
live_age_sec = age_sec(live_epoch)
progress_age = fmt_rel_age(progress_epoch)
progress_age_sec = age_sec(progress_epoch)
live_stale = is_stale(state, live_epoch, stale_sec)
progress_stale = is_stale(state, progress_epoch, stale_sec)
activity_stale = is_stale(state, activity_epoch, stale_sec)
child_report_missing_fields = result_obj.get("child_report_missing_fields")
if not isinstance(child_report_missing_fields, list):
    child_report_missing_fields = [part.strip() for part in str(child_report_missing_fields or "").split(",") if part.strip()]
state_hint, next_action = classify_hint_and_action(
    state=state,
    precedence_source=precedence_source,
    has_result_artifacts=bool(result_obj) or result_status not in (None, "") or result_exit not in (None, ""),
    has_report_artifacts=has_text(status_tail, last_tail, log_tail, commentary_tail, monitor_tail),
    live_stale=live_stale,
    progress_stale=progress_stale,
    activity_stale=activity_stale,
)

summary = {
    "run_id": run_id or None,
    "state": state or None,
    "monitor_state": monitor_state or None,
    "precedence_source": precedence_source or None,
    "state_hint": state_hint,
    "next_action": next_action,
    "event": event or None,
    "reason": reason or None,
    "alive": alive,
    "pid": pid,
    "exit_code": exit_code,
    "result_status": result_status,
    "result_exit": result_exit,
    "status_tail": status_tail or None,
    "last_tail": last_tail or None,
    "log_tail": log_tail or None,
    "commentary_tail": commentary_tail or None,
    "live_source": live_source,
    "live_tail": live_tail or None,
    "live_hash": live_hash,
    "live_age": live_age,
    "live_age_sec": live_age_sec,
    "live_stale": live_stale,
    "progress_source": progress_source,
    "progress_tail": progress_tail or None,
    "progress_hash": progress_hash,
    "progress_age": progress_age,
    "progress_age_sec": progress_age_sec,
    "progress_stale": progress_stale,
    "activity_source": activity_source,
    "activity_tail": activity_tail or None,
    "activity_hash": activity_hash,
    "activity_age": activity_age,
    "activity_age_sec": activity_age_sec,
    "activity_stale": activity_stale,
    "child_files_touched": result_obj.get("child_files_touched"),
    "child_overlap": result_obj.get("child_overlap"),
    "child_checks": result_obj.get("child_checks"),
    "child_result": result_obj.get("child_result"),
    "child_report_missing_fields": child_report_missing_fields,
    "usage_limit_retry_hint": result_obj.get("usage_limit_retry_hint"),
    "status_json": str(status_json_path) if status_json_path else None,
    "run_dir": str(run_dir) if run_dir else None,
    "paths": {
        "status_file": str(status_file) if status_file else None,
        "exit_file": str(exit_file) if exit_file else None,
        "pid_file": str(pid_file) if pid_file else None,
        "last_file": str(last_file) if last_file else None,
        "result_json": str(result_json_path) if result_json_path else None,
        "log_file": str(log_file) if log_file else None,
        "monitor_log": str(monitor_log) if monitor_log else None,
    },
}

if output_json:
    print(json.dumps(summary, ensure_ascii=False))
    raise SystemExit(0)

ordered = [
    ("RUN_ID", summary["run_id"]),
    ("STATE", summary["state"]),
    ("MONITOR_STATE", summary["monitor_state"]),
    ("PRECEDENCE_SOURCE", summary["precedence_source"]),
    ("STATE_HINT", summary["state_hint"]),
    ("NEXT_ACTION", summary["next_action"]),
    ("EVENT", summary["event"]),
    ("REASON", summary["reason"]),
    ("ALIVE", "1" if summary["alive"] else ("0" if summary["alive"] is not None else "")),
    ("PID", summary["pid"]),
    ("EXIT_CODE", summary["exit_code"]),
    ("RESULT_STATUS", summary["result_status"]),
    ("RESULT_EXIT", summary["result_exit"]),
    ("STATUS_TAIL", summary["status_tail"]),
    ("LAST_TAIL", summary["last_tail"]),
    ("LOG_TAIL", summary["log_tail"]),
    ("COMMENTARY_TAIL", summary["commentary_tail"]),
    ("LIVE_SOURCE", summary["live_source"]),
    ("LIVE_HASH", summary["live_hash"]),
    ("LIVE_AGE", summary["live_age"]),
    ("LIVE_AGE_SEC", summary["live_age_sec"]),
    ("LIVE_STALE", "1" if summary["live_stale"] else "0"),
    ("LIVE_TAIL", summary["live_tail"]),
    ("PROGRESS_SOURCE", summary["progress_source"]),
    ("PROGRESS_HASH", summary["progress_hash"]),
    ("PROGRESS_AGE", summary["progress_age"]),
    ("PROGRESS_AGE_SEC", summary["progress_age_sec"]),
    ("PROGRESS_STALE", "1" if summary["progress_stale"] else "0"),
    ("PROGRESS_TAIL", summary["progress_tail"]),
    ("ACTIVITY_SOURCE", summary["activity_source"]),
    ("ACTIVITY_HASH", summary["activity_hash"]),
    ("ACTIVITY_AGE", summary["activity_age"]),
    ("ACTIVITY_AGE_SEC", summary["activity_age_sec"]),
    ("ACTIVITY_STALE", "1" if summary["activity_stale"] else "0"),
    ("ACTIVITY_TAIL", summary["activity_tail"]),
    ("CHILD_FILES_TOUCHED", summary["child_files_touched"]),
    ("CHILD_OVERLAP", summary["child_overlap"]),
    ("CHILD_CHECKS", summary["child_checks"]),
    ("CHILD_RESULT", summary["child_result"]),
    ("CHILD_REPORT_MISSING_FIELDS", ",".join(summary["child_report_missing_fields"])),
    ("USAGE_LIMIT_RETRY_HINT", summary["usage_limit_retry_hint"]),
    ("STATUS_JSON", summary["status_json"]),
    ("RUN_DIR", summary["run_dir"]),
    ("STATUS_FILE", summary["paths"]["status_file"]),
    ("EXIT_FILE", summary["paths"]["exit_file"]),
    ("PID_FILE", summary["paths"]["pid_file"]),
    ("LAST_FILE", summary["paths"]["last_file"]),
    ("RESULT_JSON", summary["paths"]["result_json"]),
    ("LOG_FILE", summary["paths"]["log_file"]),
    ("MONITOR_LOG", summary["paths"]["monitor_log"]),
]
for key, value in ordered:
    if value is None:
        value = ""
    print(f"{key}={value}")
PY
