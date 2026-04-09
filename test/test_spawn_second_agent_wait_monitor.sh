#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPAWN="$ROOT_DIR/bin/spawn_second_agent"
CHILD_STATUS="$ROOT_DIR/scripts/child_status.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

proj="$tmp/project"
log_dir="$tmp/logs"
tool_root="$tmp/tool_root"
mkdir -p "$proj" "$log_dir" "$tool_root/bin" "$tool_root/docs"

fake_codex="$tmp/fake_codex"
cat >"$fake_codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output-last-message) out="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done
cat >/dev/null || true
sleep "${FAKE_CODEX_SLEEP_SEC:-2}"
if [[ -n "${out:-}" ]]; then
  printf '%s\n' 'CHILD_FILES_TOUCHED: none' >"$out"
  printf '%s\n' 'CHILD_OVERLAP: none' >>"$out"
  printf '%s\n' 'CHILD_CHECKS: none' >>"$out"
  printf '%s\n' 'CHILD_RESULT: wait monitor smoke' >>"$out"
fi
printf '%s\n' 'CHILD_FILES_TOUCHED: none'
printf '%s\n' 'CHILD_OVERLAP: none'
printf '%s\n' 'CHILD_CHECKS: none'
printf '%s\n' 'CHILD_RESULT: wait monitor smoke'
EOF
chmod +x "$fake_codex"

fake_chatgpt_send="$tool_root/bin/chatgpt_send"
cat >"$fake_chatgpt_send" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
exit 0
EOF
chmod +x "$fake_chatgpt_send"

out="$(FAKE_CODEX_SLEEP_SEC=3 "$SPAWN" \
  --project-path "$proj" \
  --task "Wait mode should expose progress" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --chatgpt-send-path "$fake_chatgpt_send" 2>&1)"

echo "$out" | rg -q -- '^AUTO_MONITOR=1$'
echo "$out" | rg -q -- '^CHILD_STATUS=0$'
echo "$out" | rg -q -- 'WAIT_PROGRESS state=running'

run_dir="$(echo "$out" | sed -n 's/^CHILD_RUN_DIR=//p' | head -n 1)"
monitor_status_json="$(echo "$out" | sed -n 's/^MONITOR_STATUS_JSON_FILE=//p' | head -n 1)"

[[ -d "$run_dir" ]]
[[ -f "$monitor_status_json" ]]

status_out="$("$CHILD_STATUS" --run-dir "$run_dir")"
echo "$status_out" | rg -q -- '^STATE=done_ok$'
echo "$status_out" | rg -q -- '^RESULT_STATUS=OK$'

status_json_out="$("$CHILD_STATUS" --status-json "$monitor_status_json" --json)"
python3 - "$status_json_out" <<'PY'
import json
import sys
obj = json.loads(sys.argv[1])
assert obj["state"] == "done_ok", obj
assert obj["result_status"] == "OK", obj
PY

echo "OK"
