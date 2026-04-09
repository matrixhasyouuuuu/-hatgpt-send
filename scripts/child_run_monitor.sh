#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  scripts/child_run_monitor.sh --run-dir DIR --run-id ID [options]

Required:
  --run-dir DIR
  --run-id ID

Options:
  --label TEXT
  --poll-sec N          (default: 2)
  --heartbeat-sec N     (default: 20, 0 disables heartbeats)
  --timeout-sec N       (default: 0, disabled)
  --pid-file FILE       (optional, write monitor PID to this file)
  --monitor-log FILE    (default: <run-dir>/<run-id>.monitor.log)
  --status-json FILE    (default: <run-dir>/<run-id>.monitor.status.json)
  --stdout              (mirror monitor events to stdout)
  -h, --help
USAGE
}

RUN_DIR=""
RUN_ID=""
LABEL=""
POLL_SEC=2
HEARTBEAT_SEC=20
TIMEOUT_SEC=0
MONITOR_LOG=""
STATUS_JSON=""
TO_STDOUT=0
OUT_PID_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-dir) RUN_DIR="${2:-}"; shift 2 ;;
    --run-id) RUN_ID="${2:-}"; shift 2 ;;
    --label) LABEL="${2:-}"; shift 2 ;;
    --poll-sec) POLL_SEC="${2:-}"; shift 2 ;;
    --heartbeat-sec) HEARTBEAT_SEC="${2:-}"; shift 2 ;;
    --timeout-sec) TIMEOUT_SEC="${2:-}"; shift 2 ;;
    --pid-file) OUT_PID_FILE="${2:-}"; shift 2 ;;
    --monitor-log) MONITOR_LOG="${2:-}"; shift 2 ;;
    --status-json) STATUS_JSON="${2:-}"; shift 2 ;;
    --stdout) TO_STDOUT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$RUN_DIR" || -z "$RUN_ID" ]]; then
  usage >&2
  exit 2
fi
for n in "$POLL_SEC" "$HEARTBEAT_SEC" "$TIMEOUT_SEC"; do
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then
    echo "numeric option expected, got: $n" >&2
    exit 2
  fi
done
if (( POLL_SEC < 1 )); then
  echo "--poll-sec must be >= 1" >&2
  exit 2
fi
if (( HEARTBEAT_SEC < 0 || TIMEOUT_SEC < 0 )); then
  echo "--heartbeat-sec and --timeout-sec must be >= 0" >&2
  exit 2
fi
if [[ ! -d "$RUN_DIR" ]]; then
  echo "run dir not found: $RUN_DIR" >&2
  exit 2
fi
if [[ -z "$MONITOR_LOG" ]]; then
  MONITOR_LOG="$RUN_DIR/$RUN_ID.monitor.log"
fi
if [[ -z "$STATUS_JSON" ]]; then
  STATUS_JSON="$RUN_DIR/$RUN_ID.monitor.status.json"
fi
if [[ -n "$OUT_PID_FILE" ]]; then
  mkdir -p "$(dirname "$OUT_PID_FILE")"
  printf '%s\n' "$$" >"$OUT_PID_FILE"
fi

STATUS_FILE="$RUN_DIR/$RUN_ID.status.log"
EXIT_FILE="$RUN_DIR/$RUN_ID.exit"
PID_FILE="$RUN_DIR/$RUN_ID.pid"
LAST_FILE="$RUN_DIR/$RUN_ID.last.txt"
RESULT_JSON="$RUN_DIR/child_result.json"

mkdir -p "$(dirname "$MONITOR_LOG")"
mkdir -p "$(dirname "$STATUS_JSON")"

now_iso() {
  date -Iseconds
}

short_line() {
  local line="$1"
  line="$(printf '%s' "$line" | tr '\r' ' ' | tr '\n' ' ')"
  line="$(printf '%s' "$line" | sed 's/[[:space:]]\+/ /g')"
  printf '%s' "$line" | cut -c1-240
}

log_event() {
  local msg="$1"
  local prefix="[monitor] ts=$(now_iso) run_id=${RUN_ID}"
  if [[ -n "$LABEL" ]]; then
    prefix="${prefix} label=${LABEL}"
  fi
  local line="${prefix} ${msg}"
  printf '%s\n' "$line" >>"$MONITOR_LOG"
  if [[ "$TO_STDOUT" == "1" ]]; then
    printf '%s\n' "$line"
  fi
}

status_write_seq=0
write_status_json() {
  local state="${1:-pending}"
  local event="${2:-poll}"
  local reason="${3:-}"
  local pid="${4:-}"
  local alive="${5:-0}"
  local exit_code="${6:-}"
  local result_status="${7:-}"
  local result_exit="${8:-}"
  local status_tail="${9:-}"
  local last_tail="${10:-}"
  local result_parse_err="${11:-0}"
  status_write_seq=$((status_write_seq + 1))
  python3 - "$STATUS_JSON" "$RUN_ID" "${LABEL:-}" "$state" "$event" "$reason" "$pid" "$alive" \
    "$exit_code" "$result_status" "$result_exit" "$status_tail" "$last_tail" "$result_parse_err" \
    "$MONITOR_LOG" "$STATUS_FILE" "$EXIT_FILE" "$PID_FILE" "$LAST_FILE" "$RESULT_JSON" "$status_write_seq" <<'PY' || true
import datetime as dt
import json
import pathlib
import sys

(
    out_path,
    run_id,
    label,
    state,
    event,
    reason,
    pid,
    alive,
    exit_code,
    result_status,
    result_exit,
    status_tail,
    last_tail,
    result_parse_err,
    monitor_log,
    status_file,
    exit_file,
    pid_file,
    last_file,
    result_json,
    write_seq,
) = sys.argv[1:22]

def as_int(value):
    value = (value or "").strip()
    if not value:
        return None
    try:
        return int(value)
    except Exception:
        return None

now = dt.datetime.now(dt.timezone.utc)
payload = {
    "run_id": run_id,
    "label": label or None,
    "state": state or "pending",
    "event": event or "poll",
    "reason": reason or None,
    "pid": as_int(pid),
    "alive": str(alive) == "1",
    "exit_code": as_int(exit_code),
    "result_status": result_status or None,
    "result_exit": as_int(result_exit) if as_int(result_exit) is not None else (result_exit or None),
    "status_tail": status_tail or None,
    "last_tail": last_tail or None,
    "result_parse_error": str(result_parse_err) == "1",
    "write_seq": as_int(write_seq) or 0,
    "updated_at": now.isoformat(),
    "updated_at_epoch": int(now.timestamp()),
    "paths": {
        "monitor_log": monitor_log,
        "status_file": status_file,
        "exit_file": exit_file,
        "pid_file": pid_file,
        "last_file": last_file,
        "result_json": result_json,
    },
}

target = pathlib.Path(out_path)
target.parent.mkdir(parents=True, exist_ok=True)
tmp = target.with_suffix(target.suffix + ".tmp")
tmp.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
tmp.replace(target)
PY
}

read_pid() {
  if [[ -f "$PID_FILE" ]]; then
    tr -d '[:space:]' <"$PID_FILE" 2>/dev/null || true
  fi
}

is_alive_pid() {
  local pid="${1:-}"
  [[ -n "$pid" ]] && kill -0 "$pid" >/dev/null 2>&1
}

start_epoch="$(date +%s)"
last_status_line=""
next_heartbeat_epoch=0
if (( HEARTBEAT_SEC > 0 )); then
  next_heartbeat_epoch=$((start_epoch + HEARTBEAT_SEC))
fi
dead_without_exit_reported=0

log_event "event=start poll_sec=${POLL_SEC} heartbeat_sec=${HEARTBEAT_SEC} timeout_sec=${TIMEOUT_SEC} run_dir=${RUN_DIR}"
write_status_json "starting" "start" "monitor_started" "" "0" "" "" "" "" "" "0"

while true; do
  now_epoch="$(date +%s)"
  pid="$(read_pid)"
  alive=0
  if is_alive_pid "$pid"; then
    alive=1
    dead_without_exit_reported=0
  fi

  status_line_changed=0
  if [[ -f "$STATUS_FILE" ]]; then
    cur_status_line="$(tail -n 1 "$STATUS_FILE" 2>/dev/null || true)"
    if [[ -n "$cur_status_line" && "$cur_status_line" != "$last_status_line" ]]; then
      last_status_line="$cur_status_line"
      status_line_changed=1
      log_event "event=status alive=${alive} pid=${pid:-none} tail=\"$(short_line "$cur_status_line")\""
    fi
  fi

  result_status=""
  result_exit=""
  result_missing_fields=""
  result_parse_err=0
  if [[ -f "$RESULT_JSON" ]]; then
    readarray -t result_meta < <(python3 - "$RESULT_JSON" <<'PY'
import json
import sys
try:
    obj = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("__PARSE_ERROR__")
    print("")
    print("")
    print("")
    raise SystemExit(0)
print(str(obj.get("status", "") or ""))
print(str(obj.get("exit_code", "") or ""))
raw_missing = obj.get("child_report_missing_fields", [])
if isinstance(raw_missing, list):
    print(",".join(str(x).strip() for x in raw_missing if str(x).strip()))
else:
    print(str(raw_missing or "").strip())
PY
)
    if [[ "${result_meta[0]:-}" == "__PARSE_ERROR__" ]]; then
      result_parse_err=1
      result_status=""
      result_exit=""
      result_missing_fields=""
    else
      result_status="${result_meta[0]:-}"
      result_exit="${result_meta[1]:-}"
      result_missing_fields="${result_meta[2]:-}"
    fi
  fi

  if [[ -f "$EXIT_FILE" ]]; then
    exit_code="$(tr -d '[:space:]' <"$EXIT_FILE" 2>/dev/null || true)"
    last_tail=""
    if [[ -f "$LAST_FILE" ]]; then
      last_tail="$(tail -n 1 "$LAST_FILE" 2>/dev/null || true)"
    fi
    report_incomplete=0
    if [[ -n "${result_missing_fields:-}" ]] || [[ "${result_status:-}" == "E_CHILD_REPORT_INCOMPLETE" ]]; then
      report_incomplete=1
    fi
    final_state="done_fail"
    if [[ "$exit_code" =~ ^-?[0-9]+$ ]] && [[ "$exit_code" == "0" ]] && [[ "$report_incomplete" == "0" ]]; then
      final_state="done_ok"
    fi
    if [[ "$final_state" == "done_fail" ]] && [[ "$result_exit" =~ ^-?[0-9]+$ ]] && [[ "$result_exit" == "0" ]] && [[ "$report_incomplete" == "0" ]]; then
      final_state="done_ok"
    fi
    done_reason="exit_file_present"
    if [[ "$report_incomplete" == "1" ]]; then
      done_reason="exit_file_present_report_incomplete"
    fi
    log_event "event=done exit_code=${exit_code:-none} result_status=${result_status:-none} result_exit=${result_exit:-none} report_incomplete=${report_incomplete} missing_fields=${result_missing_fields:-none} last_tail=\"$(short_line "$last_tail")\""
    write_status_json "$final_state" "done" "$done_reason" "${pid:-}" "${alive}" "${exit_code:-}" \
      "${result_status:-}" "${result_exit:-}" "${cur_status_line:-}" "${last_tail:-}" "${result_parse_err}"
    exit 0
  fi

  status_event="poll"
  status_reason="pending_no_pid"
  if [[ "$alive" == "1" ]]; then
    status_reason="pid_alive"
  elif [[ -n "$pid" ]]; then
    status_reason="pid_not_alive_exit_missing"
  fi

  if [[ "$alive" == "0" ]] && [[ -n "$pid" ]] && [[ "$dead_without_exit_reported" == "0" ]]; then
    log_event "event=pid_not_alive pid=${pid} exit_file=missing"
    dead_without_exit_reported=1
    status_event="pid_not_alive"
  fi

  if (( HEARTBEAT_SEC > 0 )) && (( now_epoch >= next_heartbeat_epoch )); then
    log_event "event=heartbeat alive=${alive} pid=${pid:-none} exit_file=missing"
    next_heartbeat_epoch=$((now_epoch + HEARTBEAT_SEC))
    if [[ "$status_event" == "poll" ]]; then
      status_event="heartbeat"
    fi
  fi

  if (( status_line_changed == 1 )); then
    if [[ "$status_event" == "poll" ]]; then
      status_event="status"
    fi
  fi

  if (( TIMEOUT_SEC > 0 )) && (( now_epoch - start_epoch >= TIMEOUT_SEC )); then
    log_event "event=timeout elapsed_sec=$((now_epoch - start_epoch))"
    write_status_json "timeout" "timeout" "elapsed_$((now_epoch - start_epoch))s" "${pid:-}" "${alive}" "" \
      "${result_status:-}" "${result_exit:-}" "${cur_status_line:-}" "" "${result_parse_err}"
    exit 124
  fi

  current_state="pending"
  if [[ "$alive" == "1" ]]; then
    current_state="running"
  elif [[ -n "$pid" ]]; then
    current_state="orphaned"
  fi
  write_status_json "$current_state" "$status_event" "$status_reason" "${pid:-}" "${alive}" "" \
    "${result_status:-}" "${result_exit:-}" "${cur_status_line:-}" "" "${result_parse_err}"

  sleep "$POLL_SEC"
done
