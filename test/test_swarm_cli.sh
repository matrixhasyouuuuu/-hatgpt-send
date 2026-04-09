#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SWARM="$ROOT_DIR/bin/swarm"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
self_pid="$$"

pools_root="$tmp/pools"
child_root="$tmp/children"
mkdir -p \
  "$pools_root/pool-1/child-a1" \
  "$pools_root/pool-1/child-a2" \
  "$pools_root/pool-orphan" \
  "$pools_root/pool-dup/dup-1" \
  "$pools_root/pool-dup/dup-2" \
  "$pools_root/pool-truth/slow-run" \
  "$pools_root/pool-truth/stale-run" \
  "$pools_root/pool-truth/orphan-run" \
  "$pools_root/pool-truth/report-run" \
  "$pools_root/pool-truth/done-run" \
  "$child_root/child-1" \
  "$child_root/child-2" \
  "$child_root/child-3" \
  "$child_root/child-4"

cat >"$pools_root/pool-1/fleet.summary.json" <<EOF
{
  "total": 2,
  "done_ok": 1,
  "done_fail": 0,
  "failed": 0,
  "running": 1,
  "pending": 0,
  "stuck": 0,
  "orphaned": 0,
  "unknown": 0,
  "child_report_missing_total": 0,
  "agents": [
    {
      "agent_id": "a1",
      "run_id": "child-a1",
      "state_class": "RUNNING",
      "reason": "pid_alive",
      "result_status": null,
      "age_sec": 2,
      "last_tail": "step=execute syntax check",
      "run_dir": "$tmp/pools/pool-1/child-a1",
      "last_file": "$tmp/pools/pool-1/a1.last.txt",
      "log_file": "$tmp/pools/pool-1/a1.log",
      "status_file": "$tmp/pools/pool-1/a1.status.log",
      "result_json": "$tmp/pools/pool-1/a1.result.json"
    },
    {
      "agent_id": "a2",
      "run_id": "child-a2",
      "state_class": "DONE_OK",
      "reason": "exit_file_zero",
      "result_status": "OK",
      "age_sec": 5,
      "last_tail": "CHILD_RESULT: tests OK",
      "run_dir": "$tmp/pools/pool-1/child-a2",
      "last_file": "$tmp/pools/pool-1/a2.last.txt",
      "log_file": "$tmp/pools/pool-1/a2.log",
      "status_file": "$tmp/pools/pool-1/a2.status.log",
      "result_json": "$tmp/pools/pool-1/a2.result.json"
    }
  ]
}
EOF
printf '%s\n' 'line 1' 'line 2' 'line 3' >"$pools_root/pool-1/a1.last.txt"
printf '%s\n' 'pool log a1' >"$pools_root/pool-1/a1.log"
printf '%s\n' 'pool status a1' >"$pools_root/pool-1/a1.status.log"
printf '%s\n' 'pool monitor a1' >"$pools_root/pool-1/child-a1/child-a1.monitor.log"
printf '%s\n' '{"status":"OK"}' >"$pools_root/pool-1/a1.result.json"
printf '%s\n' 'result ok' >"$pools_root/pool-1/a2.last.txt"

cat >"$pools_root/pool-orphan/fleet.summary.json" <<EOF
{
  "total": 1,
  "done_ok": 0,
  "done_fail": 0,
  "failed": 1,
  "running": 0,
  "pending": 0,
  "stuck": 0,
  "orphaned": 1,
  "unknown": 0,
  "child_report_missing_total": 0,
  "agents": [
    {
      "agent_id": "o1",
      "run_id": "child-o1",
      "state_class": "ORPHANED",
      "reason": "run_dir_missing",
      "result_status": null,
      "age_sec": 0,
      "last_tail": null,
      "run_dir": "$tmp/pools/pool-orphan/missing-child",
      "last_file": "$tmp/pools/pool-orphan/child-o1.last.txt",
      "log_file": "$tmp/pools/pool-orphan/child-o1.log",
      "status_file": "$tmp/pools/pool-orphan/child-o1.status.log",
      "result_json": "$tmp/pools/pool-orphan/child-o1.result.json",
      "monitor_log": "$tmp/pools/pool-orphan/child-o1.monitor.log",
      "last_update_epoch": 0
    }
  ]
}
EOF
printf '%s\n' 'pool orphan monitor line' >"$pools_root/pool-orphan/child-o1.monitor.log"

cat >"$pools_root/pool-dup/fleet.summary.json" <<EOF
{
  "total": 2,
  "done_ok": 2,
  "done_fail": 0,
  "failed": 0,
  "running": 0,
  "pending": 0,
  "stuck": 0,
  "orphaned": 0,
  "unknown": 0,
  "child_report_missing_total": 0,
  "agents": [
    {
      "agent_id": "dup",
      "run_id": "dup-1",
      "state_class": "DONE_OK",
      "result_status": "OK",
      "age_sec": 1,
      "last_tail": "dup one",
      "run_dir": "$tmp/pools/pool-dup/dup-1",
      "last_file": "$tmp/pools/pool-dup/dup-1.last.txt",
      "log_file": "$tmp/pools/pool-dup/dup-1.log",
      "status_file": "$tmp/pools/pool-dup/dup-1.status.log",
      "result_json": "$tmp/pools/pool-dup/dup-1.result.json"
    },
    {
      "agent_id": "dup",
      "run_id": "dup-2",
      "state_class": "DONE_OK",
      "result_status": "OK",
      "age_sec": 2,
      "last_tail": "dup two",
      "run_dir": "$tmp/pools/pool-dup/dup-2",
      "last_file": "$tmp/pools/pool-dup/dup-2.last.txt",
      "log_file": "$tmp/pools/pool-dup/dup-2.log",
      "status_file": "$tmp/pools/pool-dup/dup-2.status.log",
      "result_json": "$tmp/pools/pool-dup/dup-2.result.json"
    }
  ]
}
EOF
printf '%s\n' 'dup row 1' >"$pools_root/pool-dup/dup-1.last.txt"
printf '%s\n' 'dup row 2' >"$pools_root/pool-dup/dup-2.last.txt"

cat >"$pools_root/pool-truth/fleet.summary.json" <<EOF
{
  "total": 5,
  "done_ok": 2,
  "done_fail": 0,
  "failed": 1,
  "running": 2,
  "pending": 0,
  "stuck": 0,
  "orphaned": 1,
  "unknown": 0,
  "child_report_missing_total": 1,
  "agents": [
    {
      "agent_id": "slow",
      "run_id": "slow-run",
      "state_class": "RUNNING",
      "reason": "pid_alive",
      "alive": true,
      "result_status": null,
      "age_sec": 10,
      "run_dir": "$tmp/pools/pool-truth/slow-run",
      "status_file": "$tmp/pools/pool-truth/slow.status.log",
      "monitor_log": "$tmp/pools/pool-truth/slow-run/slow-run.monitor.log"
    },
    {
      "agent_id": "stale",
      "run_id": "stale-run",
      "state_class": "RUNNING",
      "reason": "pid_alive",
      "alive": true,
      "result_status": null,
      "age_sec": 20,
      "run_dir": "$tmp/pools/pool-truth/stale-run",
      "status_file": "$tmp/pools/pool-truth/stale.status.log",
      "monitor_log": "$tmp/pools/pool-truth/stale-run/stale-run.monitor.log"
    },
    {
      "agent_id": "orphan",
      "run_id": "orphan-run",
      "state_class": "ORPHANED",
      "reason": "run_dir_missing",
      "alive": false,
      "result_status": null,
      "age_sec": 30,
      "run_dir": "$tmp/pools/pool-truth/missing-orphan",
      "monitor_log": "$tmp/pools/pool-truth/orphan-run/orphan-run.monitor.log"
    },
    {
      "agent_id": "report",
      "run_id": "report-run",
      "state_class": "DONE_OK",
      "reason": "exit_file_zero",
      "alive": false,
      "result_status": "OK",
      "age_sec": 40,
      "last_tail": "CHILD_RESULT: summary ready",
      "run_dir": "$tmp/pools/pool-truth/report-run",
      "last_file": "$tmp/pools/pool-truth/report.last.txt",
      "result_child_files_touched": "bin/swarm",
      "result_child_checks": "",
      "result_child_report_missing_fields": "CHILD_CHECKS"
    },
    {
      "agent_id": "done",
      "run_id": "done-run",
      "state_class": "DONE_OK",
      "reason": "exit_file_zero",
      "alive": false,
      "result_status": "OK",
      "age_sec": 50,
      "last_tail": "CHILD_RESULT: tests OK",
      "run_dir": "$tmp/pools/pool-truth/done-run",
      "last_file": "$tmp/pools/pool-truth/done.last.txt",
      "result_child_files_touched": "none",
      "result_child_checks": "bash test/test_swarm_cli.sh"
    }
  ]
}
EOF
printf '%s\n' '[child] FLOW_OK phase=execute step=analysis' >"$pools_root/pool-truth/slow.status.log"
touch -d '10 minutes ago' "$pools_root/pool-truth/slow.status.log"
printf '%s\n' 'event=heartbeat alive=1 pid=10101' >"$pools_root/pool-truth/slow-run/slow-run.monitor.log"
printf '%s\n' '[child] FLOW_OK phase=execute step=analysis' >"$pools_root/pool-truth/stale.status.log"
touch -d '12 minutes ago' "$pools_root/pool-truth/stale.status.log"
printf '%s\n' 'event=heartbeat alive=1 pid=20202' >"$pools_root/pool-truth/stale-run/stale-run.monitor.log"
touch -d '12 minutes ago' "$pools_root/pool-truth/stale-run/stale-run.monitor.log"
printf '%s\n' 'event=pid_not_alive alive=0 exit_file=missing' >"$pools_root/pool-truth/orphan-run/orphan-run.monitor.log"
printf '%s\n' 'CHILD_RESULT: summary ready' >"$pools_root/pool-truth/report.last.txt"
printf '%s\n' 'CHILD_RESULT: tests OK' >"$pools_root/pool-truth/done.last.txt"

cat >"$child_root/child-1/child-1.monitor.status.json" <<EOF
{
  "run_id": "child-1",
  "state": "running",
  "event": "status",
  "reason": "pid_alive",
  "alive": true,
  "pid": $self_pid,
  "status_tail": "[child] ITER_STATUS step=execute status=running",
  "last_tail": "CHILD_RESULT: in progress",
  "updated_at_epoch": 2000000000,
  "paths": {
    "status_file": "$tmp/children/child-1/child-1.status.log",
    "exit_file": "$tmp/children/child-1/child-1.exit",
    "pid_file": "$tmp/children/child-1/child-1.pid",
    "last_file": "$tmp/children/child-1/child-1.last.txt",
    "result_json": "$tmp/children/child-1/child_result.json",
    "monitor_log": "$tmp/children/child-1/child-1.log"
  }
}
EOF
printf '%s\n' '[child] status line' >"$child_root/child-1/child-1.status.log"
printf '%s\n' "$self_pid" >"$child_root/child-1/child-1.pid"
printf '%s\n' 'intro' 'CHILD_RESULT: child done' >"$child_root/child-1/child-1.last.txt"
printf '%s\n' 'child log line' >"$child_root/child-1/child-1.log"
cat >"$child_root/child-1/child_result.json" <<'EOF'
{
  "status": "OK",
  "exit_code": 0,
  "child_files_touched": "none",
  "child_overlap": "none",
  "child_checks": "pytest -q"
}
EOF
printf '%s\n' '0' >"$child_root/child-1/child-1.exit"

cat >"$child_root/child-2/child-2.monitor.status.json" <<EOF
{
  "run_id": "child-2",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true,
  "pid": $self_pid,
  "status_tail": "[child] FLOW_OK phase=execute step=lint",
  "last_tail": "",
  "updated_at_epoch": 2000000100,
  "paths": {
    "status_file": "$tmp/children/child-2/child-2.status.log",
    "exit_file": "$tmp/children/child-2/child-2.exit",
    "pid_file": "$tmp/children/child-2/child-2.pid",
    "last_file": "$tmp/children/child-2/child-2.last.txt",
    "result_json": "$tmp/children/child-2/child_result.json",
    "monitor_log": "$tmp/children/child-2/child-2.monitor.log"
  }
}
EOF
printf '%s\n' '[child] FLOW_OK phase=execute step=lint' >"$child_root/child-2/child-2.status.log"
printf '%s\n' "$self_pid" >"$child_root/child-2/child-2.pid"
printf '%s\n' '' >"$child_root/child-2/child-2.last.txt"
printf '%s\n' 'child-2 log line' >"$child_root/child-2/child-2.log"

cat >"$child_root/child-3/child-3.monitor.status.json" <<EOF
{
  "run_id": "child-3",
  "state": "orphaned",
  "event": "pid_not_alive",
  "reason": "pid_not_alive_exit_missing",
  "alive": false,
  "pid": 22222,
  "status_tail": "[child] FLOW_OK phase=read",
  "last_tail": "",
  "updated_at_epoch": 1999999900,
  "paths": {
    "status_file": "$tmp/children/child-3/child-3.status.log",
    "exit_file": "$tmp/children/child-3/child-3.exit",
    "pid_file": "$tmp/children/child-3/child-3.pid",
    "last_file": "$tmp/children/child-3/child-3.last.txt",
    "result_json": "$tmp/children/child-3/child_result.json",
    "monitor_log": "$tmp/children/child-3/child-3.monitor.log"
  }
}
EOF
printf '%s\n' '[child] FLOW_OK phase=read' >"$child_root/child-3/child-3.status.log"
printf '%s\n' '22222' >"$child_root/child-3/child-3.pid"
printf '%s\n' '[monitor] event=pid_not_alive alive=0 exit_file=missing' >"$child_root/child-3/child-3.monitor.log"

sleep 1
cat >"$child_root/child-4/child-4.monitor.status.json" <<EOF
{
  "run_id": "child-4",
  "state": "running",
  "event": "heartbeat",
  "reason": "pid_alive",
  "alive": true,
  "pid": $self_pid,
  "status_tail": "[child] FLOW_OK phase=read",
  "last_tail": "",
  "updated_at_epoch": 2000000200,
  "paths": {
    "status_file": "$tmp/children/child-4/child-4.status.log",
    "exit_file": "$tmp/children/child-4/child-4.exit",
    "pid_file": "$tmp/children/child-4/child-4.pid",
    "last_file": "$tmp/children/child-4/child-4.last.txt",
    "result_json": "$tmp/children/child-4/child_result.json",
    "monitor_log": "$tmp/children/child-4/child-4.monitor.log"
  }
}
EOF
printf '%s\n' '[child] FLOW_OK phase=read' >"$child_root/child-4/child-4.status.log"
touch -d '10 minutes ago' "$child_root/child-4/child-4.status.log"
printf '%s\n' "$self_pid" >"$child_root/child-4/child-4.pid"
printf '%s\n' '' >"$child_root/child-4/child-4.last.txt"
cat >"$child_root/child-4/child-4.log" <<'EOF'
codex
child-4 commentary for coordinator
exec
child-4 live output from log
EOF
printf '%s\n' "[monitor] event=heartbeat alive=1 pid=$self_pid exit_file=missing" >"$child_root/child-4/child-4.monitor.log"

recent_out="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" recent --limit 8)"
echo "$recent_out" | rg -q -- '^CHILD child-1 state=done_ok'
echo "$recent_out" | rg -q -- '^CHILD child-2 state=running result=none alive=1'
echo "$recent_out" | rg -q -- 'child-4 .*src=log'
echo "$recent_out" | rg -q -- 'child-4 .*stale=0'
echo "$recent_out" | rg -q -- 'child-3 .*reason=pid_not_alive_exit_missing'
echo "$recent_out" | rg -q -- 'child-2 .*p_age='
echo "$recent_out" | rg -q -- 'child-2 .*stale=0'
echo "$recent_out" | rg -q -- 'child-2 .*hash='
echo "$recent_out" | rg -q -- 'child-2 .*src=status'
echo "$recent_out" | rg -q -- '^POOL pool-1 state=running'
echo "$recent_out" | rg -q -- 'pool-1 .*stale=0'

recent_running="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" recent --kind child --state running --limit 5)"
echo "$recent_running" | rg -q -- '^CHILD child-2 state=running '
echo "$recent_running" | rg -q -- '^CHILD child-4 state=running '
if echo "$recent_running" | rg -q -- 'child-1'; then
  echo "recent --state running leaked done child" >&2
  exit 1
fi

show_pool="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show pool-1)"
echo "$show_pool" | rg -q -- '^POOL_RUN=pool-1$'
echo "$show_pool" | rg -q -- '^SUMMARY total=2 failed=0 done_ok=1 .*stale_running=0$'
echo "$show_pool" | rg -q -- 'row=1 agent=a1 .*p_age='
echo "$show_pool" | rg -q -- 'row=1 agent=a1 .*stale=0'
echo "$show_pool" | rg -q -- 'row=1 agent=a1 .*reason=pid_alive'

show_orphan_pool="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show pool-orphan)"
echo "$show_orphan_pool" | rg -q -- '^POOL_RUN=pool-orphan$'
echo "$show_orphan_pool" | rg -q -- 'row=1 agent=o1 .*live_age=.* .*progress_age=\? .*reason=run_dir_missing'

show_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show child-1)"
echo "$show_child" | rg -q -- '^CHILD_RUN=child-1$'
echo "$show_child" | rg -q -- '^STATE=done_ok$'
echo "$show_child" | rg -q -- '^PRECEDENCE_SOURCE=result_status$'
echo "$show_child" | rg -q -- '^STATE_HINT=done$'
echo "$show_child" | rg -q -- '^NEXT_ACTION=inspect_result$'
echo "$show_child" | rg -q -- '^EVENT=status$'
echo "$show_child" | rg -q -- '^REASON=pid_alive$'
echo "$show_child" | rg -q -- '^UPDATED_AGE='
echo "$show_child" | rg -q -- '^CHILD_CHECKS=pytest -q$'
echo "$show_child" | rg -q -- '^ACTIVITY_SOURCE=last$'
echo "$show_child" | rg -q -- '^ACTIVITY_AGE='
echo "$show_child" | rg -q -- '^ACTIVITY_STALE=0$'

show_orphan_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show child-3)"
echo "$show_orphan_child" | rg -q -- '^STATE=orphaned$'
echo "$show_orphan_child" | rg -q -- '^EVENT=pid_not_alive$'
echo "$show_orphan_child" | rg -q -- '^REASON=pid_not_alive_exit_missing$'
echo "$show_orphan_child" | rg -q -- '^UPDATED_AGE='

show_live_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show child-4)"
echo "$show_live_child" | rg -q -- '^STATE=running$'
echo "$show_live_child" | rg -q -- '^PRECEDENCE_SOURCE=pid$'
echo "$show_live_child" | rg -q -- '^STATE_HINT=slow_active$'
echo "$show_live_child" | rg -q -- '^NEXT_ACTION=wait_slow_active$'
echo "$show_live_child" | rg -q -- '^LIVE_SOURCE=monitor$'
echo "$show_live_child" | rg -q -- '^LIVE_STALE=0$'
echo "$show_live_child" | rg -q -- '^PROGRESS_SOURCE=status$'
echo "$show_live_child" | rg -q -- '^PROGRESS_STALE=1$'
echo "$show_live_child" | rg -q -- '^COMMENTARY_TAIL=child-4 commentary for coordinator$'
echo "$show_live_child" | rg -q -- '^ACTIVITY_SOURCE=log$'
echo "$show_live_child" | rg -q -- '^ACTIVITY_TAIL=child-4 live output from log$'
echo "$show_live_child" | rg -q -- '^ACTIVITY_STALE=0$'
echo "$show_live_child" | rg -q -- '^CHILD_RESULT=pending$'

truth_pool="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" truth pool-truth)"
echo "$truth_pool" | rg -q -- '^TRUTH_RUN=pool-truth$'
echo "$truth_pool" | rg -q -- '^KIND=pool$'
echo "$truth_pool" | rg -q -- '^SUMMARY total=5 done_ok=1 done_warn=1 done_fail=0 running=1 stuck=1 orphaned=1 unknown=0 child_report_missing_total=1$'
echo "$truth_pool" | rg -q -- 'row=1 id=slow name=slow-run state=running basis=monitor alive=1 activity_src=monitor activity_age=.* patch=pending test=pending result=pending next=slow-active tail=event=heartbeat alive=1 pid=10101'
echo "$truth_pool" | rg -q -- 'row=2 id=stale name=stale-run state=stuck basis=monitor alive=1 activity_src=.* activity_age=.* patch=pending test=pending result=pending next=inspect-stuck'
echo "$truth_pool" | rg -q -- 'row=3 id=orphan name=orphan-run state=orphaned basis=monitor alive=0 activity_src=monitor activity_age=.* patch=missing test=missing result=missing next=inspect-or-relaunch'
echo "$truth_pool" | rg -q -- 'row=4 id=report name=report-run state=done_warn basis=result_status alive=0 activity_src=last activity_age=.* patch=set test=missing result=partial next=report-incomplete tail=CHILD_RESULT: summary ready'
echo "$truth_pool" | rg -q -- 'row=5 id=done name=done-run state=done_ok basis=result_status alive=0 activity_src=last activity_age=.* patch=none test=set result=ok next=integrate-result tail=CHILD_RESULT: tests OK'

truth_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" truth child-4)"
echo "$truth_child" | rg -q -- '^TRUTH_RUN=child-4$'
echo "$truth_child" | rg -q -- '^KIND=child$'
echo "$truth_child" | rg -q -- 'row=1 id=child-4 name=child-4 state=running basis=pid alive=1 activity_src=log activity_age=.* patch=pending test=pending result=pending next=slow-active tail=child-4 live output from log'

peek_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek child-1 --source last --lines 1)"
echo "$peek_child" | rg -q -- '^CHILD_RESULT: child done$'

peek_orphan_child_auto="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek child-3 --source auto --lines 1)"
echo "$peek_orphan_child_auto" | rg -q -- 'event=pid_not_alive'

show_active_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" show active-child)"
echo "$show_active_child" | rg -q -- '^CHILD_RUN=child-4$'
echo "$show_active_child" | rg -q -- '^PRECEDENCE_SOURCE=pid$'
echo "$show_active_child" | rg -q -- '^STATE_HINT=slow_active$'
echo "$show_active_child" | rg -q -- '^NEXT_ACTION=wait_slow_active$'
echo "$show_active_child" | rg -q -- '^LIVE_SOURCE=monitor$'
echo "$show_active_child" | rg -q -- '^PROGRESS_SOURCE=status$'
echo "$show_active_child" | rg -q -- '^ACTIVITY_SOURCE=log$'
echo "$show_active_child" | rg -q -- '^ACTIVITY_HASH='
echo "$show_active_child" | rg -q -- '^ACTIVITY_AGE='
echo "$show_active_child" | rg -q -- '^ACTIVITY_STALE=0$'
echo "$show_active_child" | rg -q -- '^CHILD_FILES_TOUCHED=pending$'
echo "$show_active_child" | rg -q -- '^CHILD_RESULT=pending$'

peek_latest_child="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek latest-child --source auto --lines 1)"
echo "$peek_latest_child" | rg -q -- '^child-4 live output from log$'

peek_pool="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek pool-1 --agent a1 --source last --lines 2)"
echo "$peek_pool" | rg -q -- 'line 2'
echo "$peek_pool" | rg -q -- 'line 3'

peek_pool_monitor="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek pool-1 --agent a1 --source monitor-log --lines 1)"
echo "$peek_pool_monitor" | rg -q -- '^pool monitor a1$'

peek_orphan_pool_auto="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek pool-orphan --agent o1 --source auto --lines 1)"
echo "$peek_orphan_pool_auto" | rg -q -- '^pool orphan monitor line$'

ambig_err="$tmp/ambig.err"
if "$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek pool-dup --agent dup --source last --lines 1 >"$tmp/ambig.out" 2>"$ambig_err"; then
  echo "expected ambiguous selector failure" >&2
  exit 1
fi
rg -q -- 'ambiguous agent selector in pool: dup' "$ambig_err"

peek_pool_row="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" peek pool-dup --agent '#2' --source last --lines 1)"
echo "$peek_pool_row" | rg -q -- '^dup row 2$'

watch_once="$("$SWARM" --pools-root "$pools_root" --child-root "$child_root" watch pool-1 --once)"
echo "$watch_once" | rg -q -- '^SWARM_WATCH .*changed=0 stale=0$'
echo "$watch_once" | rg -q -- 'POOL_RUN=pool-1'

echo "OK"
