#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MON="$ROOT_DIR/scripts/child_fleet_monitor.sh"

tmp="$(mktemp -d)"
sleep_pid=""
cleanup() {
  if [[ -n "${sleep_pid:-}" ]]; then
    kill "$sleep_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

pool="$tmp/pool"
mkdir -p "$pool/logs"

run_id="r_live"
agent_id="a_live"
run_dir="$pool/logs/$agent_id/$run_id"
mkdir -p "$run_dir"

sleep 60 &
sleep_pid=$!
printf '%s\n' "$sleep_pid" >"$run_dir/$run_id.pid"
printf '%s\n' "[child] ITER_STATUS step=execute status=running" >"$run_dir/$run_id.status.log"
touch -d '10 minutes ago' "$run_dir/$run_id.status.log"

cat >"$run_dir/$run_id.monitor.status.json" <<'JSON'
{
  "run_id": "r_live",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true
}
JSON

monitor_log="$pool/fleet.monitor.log"
summary_json="$pool/fleet.summary.json"
summary_csv="$pool/fleet.summary.csv"

set +e
"$MON" \
  --pool-run-dir "$pool" \
  --poll-sec 1 \
  --heartbeat-sec 0 \
  --timeout-sec 4 \
  --stuck-after-sec 30 \
  --monitor-log "$monitor_log" \
  --summary-json "$summary_json" \
  --summary-csv "$summary_csv" >"$tmp/monitor.out" 2>&1
rc=$?
set -e

[[ "$rc" == "124" ]]
test -s "$summary_json"
test -s "$summary_csv"
rg -q -- 'event=timeout' "$monitor_log"

python3 - "$summary_json" <<'PY'
import json
import sys

obj = json.load(open(sys.argv[1], encoding="utf-8"))
assert obj["total"] == 1, obj
assert obj["done_ok"] == 0, obj
assert obj["done_fail"] == 0, obj
assert obj["running"] == 1, obj
assert obj["stuck"] == 0, obj
assert obj["orphaned"] == 0, obj
assert "read_only_policy_violation_total" in obj, obj
assert "child_report_missing_total" in obj, obj
classes = {row["run_id"]: row["state_class"] for row in obj["agents"]}
assert classes["r_live"] == "RUNNING", classes
row = obj["agents"][0]
assert "result_child_files_touched" in row, row
assert "result_child_overlap" in row, row
assert "result_child_checks" in row, row
PY

echo "OK"
