#!/usr/bin/env bash
set -euo pipefail

SPAWN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/spawn_second_agent"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

proj="$tmp/project"
log_dir="$tmp/logs"
tool_root="$tmp/tool_root"
mkdir -p "$proj" "$log_dir" "$tool_root/bin" "$tool_root/docs"

# Fake codex binary for deterministic test.
fake_codex="$tmp/fake_codex"
codex_args_file="$tmp/fake_codex_args.txt"
cat >"$fake_codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out=""
args_file="${FAKE_CODEX_ARGS_FILE:-}"
if [[ -n "$args_file" ]]; then
  printf '%s\n' "$*" >"$args_file"
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output-last-message) out="${2:-}"; shift 2;;
    *) shift;;
  esac
done
prompt_payload="$(cat || true)"
if [[ "${FAKE_CODEX_ECHO_PROMPT:-0}" == "1" ]] && [[ -n "${prompt_payload:-}" ]]; then
  printf '%s' "$prompt_payload"
fi
if [[ -n "${FAKE_CODEX_SIGNAL_PARENT:-}" ]]; then
  kill "-${FAKE_CODEX_SIGNAL_PARENT}" "$PPID"
  sleep 1
  exit 0
fi
sleep_sec="${FAKE_CODEX_SLEEP_SEC:-0}"
if [[ "$sleep_sec" =~ ^[0-9]+$ ]] && (( sleep_sec > 0 )); then
  sleep "$sleep_sec"
fi
if [[ "${FAKE_CODEX_USAGE_LIMIT:-0}" == "1" ]]; then
  if [[ -n "${out:-}" ]]; then
    : >"$out"
  fi
  printf '%s\n' 'CHILD_FILES_TOUCHED: none'
  printf '%s\n' 'CHILD_OVERLAP: none'
  printf '%s\n' 'CHILD_CHECKS: none'
  printf '%s\n' "ERROR: You've hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/codex/settings/usage to purchase more credits or try again at 3:26 AM."
  exit 1
fi

emit_child_report() {
  local with_browser="${FAKE_CODEX_WITH_BROWSER_OK:-0}"
  local normalized="${FAKE_CODEX_NORMALIZED_REPORT:-0}"
  if [[ "$normalized" == "1" ]]; then
    printf '%s\n' '```text'
    if [[ "$with_browser" == "1" ]]; then
      printf '%s\n' '- CHILD_BROWSER_USED = yes ; REASON: test ; EVIDENCE: https://chatgpt.com/c/abcd-1234'
    fi
    if [[ "${FAKE_CODEX_PLACEHOLDER_REPORT:-0}" == "1" ]]; then
      printf '%s\n' '- CHILD_FILES_TOUCHED = <comma-separated paths | none>'
      printf '%s\n' '- CHILD_OVERLAP = <none | что пересеклось и что сделал>'
      printf '%s\n' '- CHILD_CHECKS = <какие проверки/тесты запускал | none>'
    elif [[ "${FAKE_CODEX_MISSING_REPORT:-0}" != "1" ]]; then
      printf '%s\n' '- CHILD_FILES_TOUCHED = none'
      printf '%s\n' '- CHILD_OVERLAP = none'
      printf '%s\n' '- CHILD_CHECKS = none'
    fi
    printf '%s\n' '- CHILD_RESULT = fake solved task'
    printf '%s\n' '```'
    return 0
  fi

  if [[ "$with_browser" == "1" ]]; then
    printf '%s\n' 'CHILD_BROWSER_USED: yes ; REASON: test ; EVIDENCE: https://chatgpt.com/c/abcd-1234'
  fi
  if [[ "${FAKE_CODEX_PLACEHOLDER_REPORT:-0}" == "1" ]]; then
    printf '%s\n' 'CHILD_FILES_TOUCHED: <comma-separated paths | none>'
    printf '%s\n' 'CHILD_OVERLAP: <none | что пересеклось и что сделал>'
    printf '%s\n' 'CHILD_CHECKS: <какие проверки/тесты запускал | none>'
  elif [[ "${FAKE_CODEX_MISSING_REPORT:-0}" != "1" ]]; then
    printf '%s\n' 'CHILD_FILES_TOUCHED: none'
    printf '%s\n' 'CHILD_OVERLAP: none'
    printf '%s\n' 'CHILD_CHECKS: none'
  fi
  printf '%s\n' 'CHILD_RESULT: fake solved task'
}

if [[ -n "${out:-}" ]]; then
  emit_child_report >"$out"
fi
if [[ "${FAKE_CODEX_WITH_BROWSER_OK:-0}" == "1" ]]; then
  printf '%s\n' 'chatgpt_send --prompt simulated'
fi
emit_child_report
exit "${FAKE_CODEX_EXIT:-0}"
EOF
chmod +x "$fake_codex"

# Fake chatgpt_send to capture child env.
fake_chatgpt_send="$tool_root/bin/chatgpt_send"
env_capture="$tmp/chatgpt_env.txt"
cat >"$fake_chatgpt_send" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\${FAKE_CHATGPT_FAIL_INIT:-0}" == "1" ]] && [[ "\$*" == *"--init-specialist"* ]]; then
  exit 5
fi
if [[ "\$*" == *"--show-chatgpt-url"* ]]; then
  echo "https://chatgpt.com/c/abcd-1234"
fi
printf 'ROOT=%s\nPORT=%s\nPROFILE=%s\nPRESERVE_TABS=%s\nLOCK_FILE=%s\nLOCK_TIMEOUT=%s\nAUTO_TIMEOUT=%s\nRUN_ID=%s\nLOG_DIR=%s\nARGS=%s\n' \
  "\${CHATGPT_SEND_ROOT:-}" \
  "\${CHATGPT_SEND_CDP_PORT:-}" \
  "\${CHATGPT_SEND_PROFILE_DIR:-}" \
  "\${CHATGPT_SEND_PRESERVE_TABS:-}" \
  "\${CHATGPT_SEND_LOCK_FILE:-}" \
  "\${CHATGPT_SEND_LOCK_TIMEOUT_SEC:-}" \
  "\${CHATGPT_SEND_AUTO_TIMEOUT_SEC:-}" \
  "\${CHATGPT_SEND_RUN_ID:-}" \
  "\${CHATGPT_SEND_LOG_DIR:-}" \
  "\$*" >>"$env_capture"
EOF
chmod +x "$fake_chatgpt_send"

out="$(CHATGPT_SEND_RUN_ID="parent-run-id" \
  CHATGPT_SEND_LOG_DIR="$tmp/parent-chatgpt-log" \
  FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Investigate and solve test issue" \
  --iterations 2 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-optional \
  --open-browser \
  --init-specialist-chat 2>&1)"

echo "$out" | rg -q -- '^RUN_ID='
echo "$out" | rg -q -- '^CHILD_RUN_ID='
echo "$out" | rg -q -- '^CHILD_RUN_DIR='
echo "$out" | rg -q -- '^STATE_ROOT='
echo "$out" | rg -q -- '^CODEX_CHATGPT_SEND_ROOT='
echo "$out" | rg -q -- '^CDP_PORT='
echo "$out" | rg -q -- '^BROWSER_POLICY=optional$'
echo "$out" | rg -q -- '^INIT_SPECIALIST_CHAT=1$'
echo "$out" | rg -q -- '^CHILD_STATUS=0$'
echo "$out" | rg -q -- '^CHILD_FILES_TOUCHED='
echo "$out" | rg -q -- '^CHILD_OVERLAP='
echo "$out" | rg -q -- '^CHILD_CHECKS='
echo "$out" | rg -q -- '^CHILD_RESULT=fake solved task$'

state_root="$(echo "$out" | sed -n 's/^STATE_ROOT=//p' | head -n 1)"
run_id="$(echo "$out" | sed -n 's/^RUN_ID=//p' | head -n 1)"
codex_chatgpt_root="$(echo "$out" | sed -n 's/^CODEX_CHATGPT_SEND_ROOT=//p' | head -n 1)"
cdp_port="$(echo "$out" | sed -n 's/^CDP_PORT=//p' | head -n 1)"
browser_mode="$(echo "$out" | sed -n 's/^BROWSER_MODE=//p' | head -n 1)"
run_dir="$(echo "$out" | sed -n 's/^CHILD_RUN_DIR=//p' | head -n 1)"
last_file="$(echo "$out" | sed -n 's/^LAST_FILE=//p' | head -n 1)"
log_file="$(echo "$out" | sed -n 's/^LOG_FILE=//p' | head -n 1)"
status_file="$(echo "$out" | sed -n 's/^STATUS_FILE=//p' | head -n 1)"
child_result_json="$(echo "$out" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
child_chatgpt_log_dir="$(echo "$out" | sed -n 's/^CHILD_CHATGPT_SEND_LOG_DIR=//p' | head -n 1)"

[[ -d "$state_root" ]]
[[ -d "$codex_chatgpt_root" ]]
[[ -d "$run_dir" ]]
[[ -f "$last_file" ]]
[[ -f "$log_file" ]]
[[ -f "$status_file" ]]
test -s "$child_result_json"
rg -q -- '^CHILD_RESULT: fake solved task$' "$last_file"
rg -q -- '^\[child\] ITER_STATUS step=bootstrap status=done reason=runner_started' "$log_file"
rg -q -- '^\[child\] ITER_STATUS step=final status=done reason=child_completed' "$log_file"
rg -q -- '^\[child\] FLOW_OK phase=read' "$log_file"
rg -q -- '^\[child\] FLOW_OK phase=report' "$log_file"
# Emit markers into test stdout so release_gate_check can see child status lines.
grep -E '^\[child\] ITER_STATUS ' "$log_file" | sed -n '1,8p'
printf '%s\n' "CHILD_RUN_DIR=$run_dir"
[[ "$browser_mode" == "shared" ]]
[[ "$state_root" == "$tool_root/state/child-agents-shared/"* ]]
[[ "$codex_chatgpt_root" == "$proj/.chatgpt_send_child_state/"* ]]
[[ "$cdp_port" == "9222" ]]
[[ "$run_dir" == "$log_dir/child-"* ]]
rg -q -- '"run_id"' "$child_result_json"
rg -q -- '"status"' "$child_result_json"
rg -q -- '"exit_code"' "$child_result_json"
rg -q -- '"browser_policy"' "$child_result_json"
rg -q -- '"browser_used"' "$child_result_json"
rg -q -- '"slot_used"' "$child_result_json"
rg -q -- '"child_sandbox_mode"' "$child_result_json"
rg -q -- '"child_files_touched"' "$child_result_json"
rg -q -- '"child_overlap"' "$child_result_json"
rg -q -- '"child_checks"' "$child_result_json"
rg -q -- '"child_report_missing_fields"' "$child_result_json"
rg -q -- '"read_only_policy_enforced"' "$child_result_json"
rg -q -- '"read_only_policy_violation"' "$child_result_json"

# Verify default codex arg for non-trusted/non-git directories is passed.
rg -q -- '--ephemeral' "$codex_args_file"
rg -q -- '--skip-git-repo-check' "$codex_args_file"

# Verify browser helper received child env.
rg -q -- "ROOT=$codex_chatgpt_root" "$env_capture"
rg -q -- "PORT=$cdp_port" "$env_capture"
rg -q -- "PROFILE=$tool_root/state/manual-login-profile" "$env_capture"
rg -q -- "PRESERVE_TABS=1" "$env_capture"
rg -q -- "LOCK_FILE=/tmp/chatgpt-send-shared-browser.lock" "$env_capture"
rg -q -- "LOCK_TIMEOUT=180" "$env_capture"
rg -q -- "AUTO_TIMEOUT=120" "$env_capture"
rg -q -- "RUN_ID=$run_id" "$env_capture"
rg -q -- "LOG_DIR=$child_chatgpt_log_dir" "$env_capture"
rg -q -- "ARGS=--open-browser --chatgpt-url https://chatgpt.com/" "$env_capture"
rg -q -- 'ARGS=.*--init-specialist --topic child-' "$env_capture"
rg -q -- '^\[child\] pinned_route_url=https://chatgpt.com/c/abcd-1234$' "$log_file"

# Verify default mode is local non-browser unless browser flags are requested.
: >"$env_capture"
out_default="$(FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Default child should stay local" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
echo "$out_default" | rg -q -- '^BROWSER_POLICY=disabled$'
echo "$out_default" | rg -q -- '^INIT_SPECIALIST_CHAT=0$'
echo "$out_default" | rg -q -- '^OPEN_BROWSER_EFFECTIVE=0$'
echo "$out_default" | rg -q -- '^CHILD_STATUS=0$'
if [[ -s "$env_capture" ]]; then
  echo "unexpected browser helper activity in default non-browser mode" >&2
  exit 1
fi

# Verify browser-disabled policy never opens browser.
: >"$env_capture"
out_disabled="$(FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "No browser task" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-disabled 2>&1)"
echo "$out_disabled" | rg -q -- '^BROWSER_POLICY=disabled$'
disabled_log_file="$(echo "$out_disabled" | sed -n 's/^LOG_FILE=//p' | head -n 1)"
disabled_result_json="$(echo "$out_disabled" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
if rg -q -- 'ARGS=--open-browser --chatgpt-url https://chatgpt.com/' "$env_capture"; then
  echo "unexpected browser open in --browser-disabled mode" >&2
  exit 1
fi
! rg -q -- 'SLOT_ACQUIRE' "$disabled_log_file"
rg -q -- 'SLOT_SKIP reason=browser_disabled' "$disabled_log_file"
rg -q -- '"browser_policy"[[:space:]]*:[[:space:]]*"disabled"' "$disabled_result_json"
rg -q -- '"slot_used"[[:space:]]*:[[:space:]]*false' "$disabled_result_json"
rg -q -- '"browser_used"[[:space:]]*:[[:space:]]*false' "$disabled_result_json"

# Verify browser-required policy fails without explicit CHILD_BROWSER_USED: yes evidence.
set +e
out_required="$(FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Browser required task" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-required 2>&1)"
st_required=$?
set -e
[[ "$st_required" -ne 0 ]]
echo "$out_required" | rg -q -- '^BROWSER_POLICY=required$'
echo "$out_required" | rg -q -- '^CHILD_STATUS_NOTE=browser_policy_failed$'
required_result_json="$(echo "$out_required" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$required_result_json"

# Verify browser-required passes when browser evidence is emitted by transport
# (child did not issue chatgpt_send --prompt, but browser usage is proven).
out_required_transport_ok="$(CHATGPT_SEND_FORCE_CHAT_URL='https://chatgpt.com/c/abcd-1234' FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Browser required with transport-side evidence" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-required \
  --init-specialist-chat \
  --open-browser 2>&1)"
echo "$out_required_transport_ok" | rg -q -- '^BROWSER_POLICY=required$'
echo "$out_required_transport_ok" | rg -q -- '^CHILD_STATUS=0$'
required_transport_ok_result_json="$(echo "$out_required_transport_ok" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$required_transport_ok_result_json"
rg -q -- '"browser_used"[[:space:]]*:[[:space:]]*true' "$required_transport_ok_result_json"

# Verify browser-required passes when child provides valid browser evidence,
# even if early specialist_chat_url sync is empty.
out_required_ok="$(FAKE_CODEX_WITH_BROWSER_OK=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Browser required with proven evidence" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-required 2>&1)"
echo "$out_required_ok" | rg -q -- '^BROWSER_POLICY=required$'
echo "$out_required_ok" | rg -q -- '^CHILD_STATUS=0$'
required_ok_result_json="$(echo "$out_required_ok" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$required_ok_result_json"

# Verify markdown/bullet/equals CHILD_* formatting still satisfies browser-required policy
# and yields the normalized final result back to coordinator.
out_required_markdown_ok="$(FAKE_CODEX_WITH_BROWSER_OK=1 FAKE_CODEX_NORMALIZED_REPORT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Browser required with markdown CHILD_* report" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-required 2>&1)"
echo "$out_required_markdown_ok" | rg -q -- '^CHILD_STATUS=0$'
echo "$out_required_markdown_ok" | rg -q -- '^CHILD_FILES_TOUCHED=none$'
echo "$out_required_markdown_ok" | rg -q -- '^CHILD_OVERLAP=none$'
echo "$out_required_markdown_ok" | rg -q -- '^CHILD_CHECKS=none$'
echo "$out_required_markdown_ok" | rg -q -- '^CHILD_RESULT=fake solved task$'
required_markdown_result_json="$(echo "$out_required_markdown_ok" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$required_markdown_result_json"
rg -q -- '"browser_used"[[:space:]]*:[[:space:]]*true' "$required_markdown_result_json"
rg -q -- '"child_result"[[:space:]]*:[[:space:]]*"fake solved task"' "$required_markdown_result_json"

# Verify non-zero codex exit is normalized when CHILD_RESULT is present.
out_nonzero_ok="$(FAKE_CODEX_EXIT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Codex non-zero but child result exists" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
echo "$out_nonzero_ok" | rg -q -- '^CHILD_STATUS=0$'
echo "$out_nonzero_ok" | rg -q -- '^CHILD_RESULT=fake solved task$'
nonzero_result_json="$(echo "$out_nonzero_ok" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$nonzero_result_json"

# Verify markdown/bullet/equals CHILD_RESULT still unlocks non-zero normalization.
out_nonzero_markdown_ok="$(FAKE_CODEX_NORMALIZED_REPORT=1 FAKE_CODEX_EXIT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Codex non-zero but markdown child result exists" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
echo "$out_nonzero_markdown_ok" | rg -q -- '^CHILD_STATUS=0$'
echo "$out_nonzero_markdown_ok" | rg -q -- '^CHILD_RESULT=fake solved task$'
nonzero_markdown_result_json="$(echo "$out_nonzero_markdown_ok" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$nonzero_markdown_result_json"
rg -q -- '"child_result_source"[[:space:]]*:[[:space:]]*"last_file_normalized"' "$nonzero_markdown_result_json"

# Verify usage-limit failures are exposed explicitly and are not masked as generic child failures.
set +e
out_usage_limit="$(FAKE_CODEX_USAGE_LIMIT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Codex usage limit should surface as runtime capacity failure" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
st_usage_limit=$?
set -e
[[ "$st_usage_limit" == "1" ]]
echo "$out_usage_limit" | rg -q -- '^CHILD_STATUS=1$'
echo "$out_usage_limit" | rg -q -- '^CHILD_RESULT_STATUS=E_CHILD_USAGE_LIMIT$'
echo "$out_usage_limit" | rg -q -- '^CHILD_STATUS_NOTE=usage_limit$'
usage_limit_result_json="$(echo "$out_usage_limit" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$usage_limit_result_json"
rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_USAGE_LIMIT"' "$usage_limit_result_json"

# Verify incomplete child report fails strict completion gate.
set +e
out_incomplete="$(FAKE_CODEX_MISSING_REPORT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Codex returned result without report fields" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
st_incomplete=$?
set -e
[[ "$st_incomplete" == "48" ]]
echo "$out_incomplete" | rg -q -- '^CHILD_STATUS=48$'
echo "$out_incomplete" | rg -q -- '^CHILD_STATUS_NOTE=report_incomplete$'
echo "$out_incomplete" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_FILES_TOUCHED'
incomplete_result_json="$(echo "$out_incomplete" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$incomplete_result_json"
rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_REPORT_INCOMPLETE"' "$incomplete_result_json"
rg -q -- '"child_report_missing_fields"[[:space:]]*:[[:space:]]*\[' "$incomplete_result_json"

# Verify literal placeholder report fields do not satisfy completion gate.
set +e
out_placeholder="$(FAKE_CODEX_PLACEHOLDER_REPORT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Codex returned placeholder report fields" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
st_placeholder=$?
set -e
[[ "$st_placeholder" == "48" ]]
echo "$out_placeholder" | rg -q -- '^CHILD_STATUS=48$'
echo "$out_placeholder" | rg -q -- '^CHILD_STATUS_NOTE=report_incomplete$'
echo "$out_placeholder" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_FILES_TOUCHED'
echo "$out_placeholder" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_OVERLAP'
echo "$out_placeholder" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_CHECKS'
placeholder_result_json="$(echo "$out_placeholder" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$placeholder_result_json"
rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_REPORT_INCOMPLETE"' "$placeholder_result_json"

# Verify placeholder CHILD_* values wrapped in markdown/code-fence are still rejected.
set +e
out_placeholder_markdown="$(FAKE_CODEX_PLACEHOLDER_REPORT=1 FAKE_CODEX_NORMALIZED_REPORT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Markdown placeholder report fields must still fail" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
st_placeholder_markdown=$?
set -e
[[ "$st_placeholder_markdown" == "48" ]]
echo "$out_placeholder_markdown" | rg -q -- '^CHILD_STATUS=48$'
echo "$out_placeholder_markdown" | rg -q -- '^CHILD_STATUS_NOTE=report_incomplete$'
echo "$out_placeholder_markdown" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_FILES_TOUCHED'
echo "$out_placeholder_markdown" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_OVERLAP'
echo "$out_placeholder_markdown" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_CHECKS'
placeholder_markdown_result_json="$(echo "$out_placeholder_markdown" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$placeholder_markdown_result_json"
rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_REPORT_INCOMPLETE"' "$placeholder_markdown_result_json"

# Verify prompt text echoed into log_file does not trigger false read-only violation.
set +e
out_prompt_polluted="$(FAKE_CODEX_ECHO_PROMPT=1 FAKE_CODEX_MISSING_REPORT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Prompt contamination should not become CHILD_* report fields" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --read-only-task 2>&1)"
st_prompt_polluted=$?
set -e
[[ "$st_prompt_polluted" == "48" ]]
echo "$out_prompt_polluted" | rg -q -- '^CHILD_STATUS=48$'
echo "$out_prompt_polluted" | rg -q -- '^CHILD_STATUS_NOTE=report_incomplete$'
echo "$out_prompt_polluted" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_FILES_TOUCHED'
echo "$out_prompt_polluted" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_OVERLAP'
echo "$out_prompt_polluted" | rg -q -- '^CHILD_REPORT_MISSING_FIELDS=.*CHILD_CHECKS'
if echo "$out_prompt_polluted" | rg -q -- '^CHILD_STATUS_NOTE=read_only_policy_failed$'; then
  echo "prompt contamination incorrectly triggered read-only failure" >&2
  exit 1
fi
prompt_polluted_log="$(echo "$out_prompt_polluted" | sed -n 's/^LOG_FILE=//p' | head -n 1)"
test -s "$prompt_polluted_log"
rg -q -- 'report_completeness_check=failed code=48' "$prompt_polluted_log"
if rg -q -- 'read_only_policy_check=failed code=47' "$prompt_polluted_log"; then
  echo "prompt contamination incorrectly triggered read_only_policy_check failure" >&2
  exit 1
fi
prompt_polluted_result_json="$(echo "$out_prompt_polluted" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
test -s "$prompt_polluted_result_json"
rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_REPORT_INCOMPLETE"' "$prompt_polluted_result_json"
rg -q -- '"read_only_policy_violation"[[:space:]]*:[[:space:]]*false' "$prompt_polluted_result_json"

# Verify TERM to runner does not produce false done_ok on incomplete child run.
signal_log_dir="$tmp/logs_signal"
mkdir -p "$signal_log_dir"
set +e
out_signal="$(FAKE_CODEX_SIGNAL_PARENT=TERM FAKE_CODEX_SLEEP_SEC=5 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Signal-interrupted child should not become false OK" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$signal_log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"
st_signal=$?
set -e
signal_exit_file="$(echo "$out_signal" | sed -n 's/^EXIT_FILE=//p' | head -n 1)"
signal_result_json="$(echo "$out_signal" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
signal_log_file="$(echo "$out_signal" | sed -n 's/^LOG_FILE=//p' | head -n 1)"
if [[ "$st_signal" == "143" ]]; then
  [[ -f "$signal_exit_file" ]]
  test -s "$signal_result_json"
  [[ "$(cat "$signal_exit_file")" == "143" ]]
  rg -q -- '^CHILD_STATUS=143$' <<<"$out_signal"
  rg -q -- 'abort_signal=TERM rc=143' "$signal_log_file"
  rg -q -- '"status"[[:space:]]*:[[:space:]]*"E_CHILD_ABORTED_TERM"' "$signal_result_json"
  rg -q -- '"exit_code"[[:space:]]*:[[:space:]]*143' "$signal_result_json"
  rg -q -- '"child_report_missing_fields"[[:space:]]*:[[:space:]]*\[' "$signal_result_json"
  rg -q -- '"CHILD_FILES_TOUCHED"' "$signal_result_json"
elif [[ "$st_signal" == "71" ]]; then
  rg -q -- '^CHILD_STATUS=71$' <<<"$out_signal"
  rg -q -- '^CHILD_STATUS_NOTE=orphaned_exit_missing$' <<<"$out_signal"
else
  echo "unexpected signal test status: $st_signal" >&2
  exit 1
fi

# Verify early failure still writes exit metadata so coordinator won't hang.
set +e
out_fail_fast="$(FAKE_CHATGPT_FAIL_INIT=1 FAKE_CODEX_ARGS_FILE="$codex_args_file" "$SPAWN" \
  --project-path "$proj" \
  --task "Init should fail fast" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" \
  --browser-required 2>&1)"
st_fail_fast=$?
set -e
[[ "$st_fail_fast" -ne 0 ]]
echo "$out_fail_fast" | rg -q -- '^CHILD_STATUS='
exit_file_fail_fast="$(echo "$out_fail_fast" | sed -n 's/^EXIT_FILE=//p' | head -n 1)"
result_json_fail_fast="$(echo "$out_fail_fast" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
[[ -n "$exit_file_fail_fast" ]]
[[ -f "$exit_file_fail_fast" ]]
test -s "$result_json_fail_fast"

echo "OK"
