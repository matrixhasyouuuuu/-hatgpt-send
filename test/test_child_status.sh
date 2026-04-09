#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATUS="$ROOT_DIR/scripts/child_status.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

self_pid="$$"

run_dir_active="$tmp/child-active"
mkdir -p "$run_dir_active"
printf '%s\n' '[child] ITER_STATUS step=execute status=running' >"$run_dir_active/child-active.status.log"
printf '%s\n' "$self_pid" >"$run_dir_active/child-active.pid"
cat >"$run_dir_active/child-active.monitor.status.json" <<EOF
{
  "run_id": "child-active",
  "state": "running",
  "event": "status",
  "reason": "pid_alive",
  "alive": true,
  "pid": $self_pid,
  "status_tail": "[child] ITER_STATUS step=execute status=running",
  "paths": {
    "status_file": "$run_dir_active/child-active.status.log",
    "exit_file": "$run_dir_active/child-active.exit",
    "pid_file": "$run_dir_active/child-active.pid",
    "last_file": "$run_dir_active/child-active.last.txt",
    "result_json": "$run_dir_active/child_result.json"
  }
}
EOF

out_active="$("$STATUS" --run-dir "$run_dir_active")"
echo "$out_active" | rg -q -- '^RUN_ID=child-active$'
echo "$out_active" | rg -q -- '^STATE=running$'
echo "$out_active" | rg -q -- '^MONITOR_STATE=running$'
echo "$out_active" | rg -q -- '^PRECEDENCE_SOURCE=pid$'
echo "$out_active" | rg -q -- '^STATE_HINT=active$'
echo "$out_active" | rg -q -- '^NEXT_ACTION=continue$'
echo "$out_active" | rg -q -- '^ALIVE=1$'

run_dir_done="$tmp/child-result"
mkdir -p "$run_dir_done"
printf '%s\n' '[child] ITER_STATUS step=final status=running' >"$run_dir_done/child-result.status.log"
printf '%s\n' "$self_pid" >"$run_dir_done/child-result.pid"
cat >"$run_dir_done/child-result.monitor.status.json" <<EOF
{
  "run_id": "child-result",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true,
  "pid": $self_pid,
  "status_tail": "[child] ITER_STATUS step=final status=running",
  "paths": {
    "status_file": "$run_dir_done/child-result.status.log",
    "exit_file": "$run_dir_done/child-result.exit",
    "pid_file": "$run_dir_done/child-result.pid",
    "last_file": "$run_dir_done/child-result.last.txt",
    "result_json": "$run_dir_done/child_result.json"
  }
}
EOF
cat >"$run_dir_done/child_result.json" <<'EOF'
{
  "run_id": "child-result",
  "status": "OK",
  "exit_code": 0,
  "child_files_touched": "bin/swarm",
  "child_overlap": "none",
  "child_checks": "bash test/test_swarm_cli.sh",
  "child_result": "compact board added"
}
EOF

out_done="$("$STATUS" --run-dir "$run_dir_done")"
echo "$out_done" | rg -q -- '^STATE=done_ok$'
echo "$out_done" | rg -q -- '^PRECEDENCE_SOURCE=result_status$'
echo "$out_done" | rg -q -- '^STATE_HINT=done$'
echo "$out_done" | rg -q -- '^NEXT_ACTION=inspect_result$'
echo "$out_done" | rg -q -- '^RESULT_STATUS=OK$'
echo "$out_done" | rg -q -- '^RESULT_EXIT=0$'
echo "$out_done" | rg -q -- '^CHILD_FILES_TOUCHED=bin/swarm$'
echo "$out_done" | rg -q -- '^CHILD_OVERLAP=none$'
echo "$out_done" | rg -q -- '^CHILD_CHECKS=bash test/test_swarm_cli.sh$'
echo "$out_done" | rg -q -- '^CHILD_RESULT=compact board added$'

run_dir_slow="$tmp/child-slow"
mkdir -p "$run_dir_slow"
printf '%s\n' '[child] FLOW_OK phase=read' >"$run_dir_slow/child-slow.status.log"
touch -d '10 minutes ago' "$run_dir_slow/child-slow.status.log"
printf '%s\n' '[monitor] event=heartbeat alive=1 exit_file=missing' >"$run_dir_slow/child-slow.monitor.log"
cat >"$run_dir_slow/child-slow.monitor.status.json" <<EOF
{
  "run_id": "child-slow",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true,
  "status_tail": "[child] FLOW_OK phase=read",
  "paths": {
    "status_file": "$run_dir_slow/child-slow.status.log",
    "exit_file": "$run_dir_slow/child-slow.exit",
    "pid_file": "$run_dir_slow/child-slow.pid",
    "last_file": "$run_dir_slow/child-slow.last.txt",
    "result_json": "$run_dir_slow/child_result.json",
    "monitor_log": "$run_dir_slow/child-slow.monitor.log"
  }
}
EOF

out_slow="$("$STATUS" --run-dir "$run_dir_slow")"
echo "$out_slow" | rg -q -- '^STATE=running$'
echo "$out_slow" | rg -q -- '^PRECEDENCE_SOURCE=monitor$'
echo "$out_slow" | rg -q -- '^STATE_HINT=slow_active$'
echo "$out_slow" | rg -q -- '^NEXT_ACTION=wait_slow_active$'
echo "$out_slow" | rg -q -- '^LIVE_SOURCE=monitor$'
echo "$out_slow" | rg -q -- '^LIVE_STALE=0$'
echo "$out_slow" | rg -q -- '^PROGRESS_SOURCE=status$'
echo "$out_slow" | rg -q -- '^PROGRESS_STALE=1$'
echo "$out_slow" | rg -q -- '^ACTIVITY_SOURCE=monitor$'

slow_json="$("$STATUS" --run-dir "$run_dir_slow" --json)"
python3 - "$slow_json" <<'PY'
import json
import sys

obj = json.loads(sys.argv[1])
assert obj["state"] == "running", obj
assert obj["precedence_source"] == "monitor", obj
assert obj["state_hint"] == "slow_active", obj
assert obj["next_action"] == "wait_slow_active", obj
assert obj["live_stale"] is False, obj
assert obj["progress_stale"] is True, obj
PY

run_dir_orphan="$tmp/child-orphan"
mkdir -p "$run_dir_orphan"
printf '%s\n' '[child] ITER_STATUS step=execute status=running' >"$run_dir_orphan/child-orphan.status.log"
printf '%s\n' '99999999' >"$run_dir_orphan/child-orphan.pid"
cat >"$run_dir_orphan/child-orphan.monitor.status.json" <<EOF
{
  "run_id": "child-orphan",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true,
  "pid": 99999999,
  "status_tail": "[child] ITER_STATUS step=execute status=running",
  "paths": {
    "status_file": "$run_dir_orphan/child-orphan.status.log",
    "exit_file": "$run_dir_orphan/child-orphan.exit",
    "pid_file": "$run_dir_orphan/child-orphan.pid",
    "last_file": "$run_dir_orphan/child-orphan.last.txt",
    "result_json": "$run_dir_orphan/child_result.json"
  }
}
EOF

out_orphan="$("$STATUS" --run-dir "$run_dir_orphan")"
echo "$out_orphan" | rg -q -- '^STATE=orphaned$'
echo "$out_orphan" | rg -q -- '^PRECEDENCE_SOURCE=pid$'
echo "$out_orphan" | rg -q -- '^STATE_HINT=orphaned$'
echo "$out_orphan" | rg -q -- '^NEXT_ACTION=inspect_orphan$'
echo "$out_orphan" | rg -q -- '^ALIVE=0$'

echo "OK"
