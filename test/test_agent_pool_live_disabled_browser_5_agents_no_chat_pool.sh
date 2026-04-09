#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
POOL_RUN="$ROOT_DIR/scripts/agent_pool_run.sh"
CHATGPT_SEND_BIN="$ROOT_DIR/bin/chatgpt_send"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

proj="$tmp/project"
mkdir -p "$proj"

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
if [[ -n "${out:-}" ]]; then
  printf '%s\n' 'CHILD_FILES_TOUCHED: none' >"$out"
  printf '%s\n' 'CHILD_OVERLAP: none' >>"$out"
  printf '%s\n' 'CHILD_CHECKS: none' >>"$out"
  printf '%s\n' 'CHILD_RESULT: live disabled-browser pool done' >>"$out"
fi
printf '%s\n' 'CHILD_FILES_TOUCHED: none'
printf '%s\n' 'CHILD_OVERLAP: none'
printf '%s\n' 'CHILD_CHECKS: none'
printf '%s\n' 'CHILD_RESULT: live disabled-browser pool done'
EOF
chmod +x "$fake_codex"

tasks_file="$tmp/tasks.txt"
cat >"$tasks_file" <<'EOF'
Collect diagnostics for module A
Collect diagnostics for module B
Collect diagnostics for module C
Collect diagnostics for module D
Collect diagnostics for module E
EOF

pool_dir="$tmp/pool_run"
out="$(
  POOL_LOCK_FILE="$tmp/pool.lock" \
  "$POOL_RUN" \
    --project-path "$proj" \
    --tasks-file "$tasks_file" \
    --mode live \
    --concurrency 5 \
    --iterations 1 \
    --retry-max 0 \
    --log-dir "$pool_dir" \
    --browser-policy disabled \
    --no-open-browser \
    --no-init-specialist-chat \
    --codex-bin "$fake_codex" \
    --chatgpt-send-path "$CHATGPT_SEND_BIN" 2>&1
)"

echo "$out" | rg -q -- '^POOL_STATUS=OK$'
summary_jsonl="$(echo "$out" | sed -n 's/^POOL_SUMMARY_JSONL=//p' | tail -n 1)"
final_summary_jsonl="$(echo "$out" | sed -n 's/^POOL_FINAL_SUMMARY_JSONL=//p' | tail -n 1)"
test -s "$summary_jsonl"
test -s "$final_summary_jsonl"
[[ "$(wc -l <"$summary_jsonl" | tr -d '[:space:]')" == "5" ]]
[[ "$(wc -l <"$final_summary_jsonl" | tr -d '[:space:]')" == "5" ]]

python3 - "$summary_jsonl" "$final_summary_jsonl" <<'PY'
import json
import pathlib
import sys

summary_rows = [
    json.loads(line)
    for line in pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
    if line.strip()
]
if len(summary_rows) != 5:
    raise SystemExit(f"expected 5 summary rows, got {len(summary_rows)}")

for row in summary_rows:
    if row.get("spawn_rc") != 0:
        raise SystemExit(f"spawn_rc != 0 for agent {row.get('agent')}: {row.get('spawn_rc')}")
    if row.get("fail_kind") != "OK":
        raise SystemExit(f"fail_kind must be OK for live disabled-browser run: {row.get('fail_kind')}")
    if row.get("assigned_chat_url", "") != "":
        raise SystemExit(f"assigned_chat_url must stay empty when browser is disabled: {row.get('assigned_chat_url')}")
    result_json = pathlib.Path(row.get("result_json", ""))
    if not result_json.exists():
        raise SystemExit(f"missing result_json for agent {row.get('agent')}: {result_json}")
    result_obj = json.loads(result_json.read_text(encoding="utf-8"))
    if result_obj.get("status") != "OK":
        raise SystemExit(f"unexpected status for agent {row.get('agent')}: {result_obj.get('status')}")

final_rows = [
    json.loads(line)
    for line in pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").splitlines()
    if line.strip()
]
if len(final_rows) != 5:
    raise SystemExit(f"expected 5 final rows, got {len(final_rows)}")
for row in final_rows:
    if row.get("final_status") != "ok":
        raise SystemExit(f"final_status must be ok: {row}")
    if row.get("fail_kind") != "OK":
        raise SystemExit(f"final fail_kind must be OK: {row}")
PY

echo "OK"
