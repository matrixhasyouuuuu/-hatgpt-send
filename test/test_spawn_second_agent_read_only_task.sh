#!/usr/bin/env bash
set -euo pipefail

SPAWN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/spawn_second_agent"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

proj="$tmp/project"
log_dir="$tmp/logs"
mkdir -p "$proj" "$log_dir"

arg_log="$tmp/codex_args.txt"
fake_codex="$tmp/fake_codex"
cat >"$fake_codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
arg_log="${FAKE_CODEX_ARG_LOG:?}"
printf '%s\n' "$@" >"$arg_log"

out=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output-last-message) out="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done

cat >/dev/null || true
touched_line="none"
if [[ "${FAKE_TOUCH_VIOLATION:-0}" == "1" ]]; then
  touched_line="src/violation.txt"
fi
if [[ -n "${out:-}" ]]; then
  {
    echo "CHILD_FILES_TOUCHED: ${touched_line}"
    echo "CHILD_OVERLAP: none"
    echo "CHILD_CHECKS: none"
    echo "CHILD_RESULT: read-only sandbox test OK"
  } >"$out"
fi
echo "CHILD_RESULT: read-only sandbox test OK"
EOF
chmod +x "$fake_codex"

out="$(FAKE_CODEX_ARG_LOG="$arg_log" "$SPAWN" \
  --project-path "$proj" \
  --task "Read-only smoke" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --browser-disabled \
  --read-only-task 2>&1)"

echo "$out" | rg -q '^CHILD_SANDBOX_MODE=read-only$'
echo "$out" | rg -q '^CHILD_STATUS=0$'
echo "$out" | rg -q '^CHILD_FILES_TOUCHED=none$'
echo "$out" | rg -q '^CHILD_OVERLAP=none$'
echo "$out" | rg -q '^CHILD_CHECKS=none$'
echo "$out" | rg -q '^CHILD_RESULT=CHILD_RESULT: read-only sandbox test OK$'

run_dir="$(echo "$out" | sed -n 's/^CHILD_RUN_DIR=//p' | head -n 1)"
run_id="$(echo "$out" | sed -n 's/^RUN_ID=//p' | head -n 1)"
prompt_file="$run_dir/$run_id.prompt.txt"
[[ -f "$prompt_file" ]]

rg -q 'Child sandbox mode: read-only' "$prompt_file"
rg -q 'Read-only mode: нельзя изменять/создавать/удалять файлы' "$prompt_file"
rg -q 'Не копируй текст в угловых скобках буквально' "$prompt_file"

probe_backtick="$tmp/prompt_backtick_probe"
probe_dollar="$tmp/prompt_dollar_probe"
danger_task='Literal backtick `touch '"$probe_backtick"'` and literal dollar $(touch '"$probe_dollar"')'
danger_out="$(FAKE_CODEX_ARG_LOG="$arg_log" "$SPAWN" \
  --project-path "$proj" \
  --task "$danger_task" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --browser-disabled \
  --read-only-task 2>&1)"
danger_run_dir="$(echo "$danger_out" | sed -n 's/^CHILD_RUN_DIR=//p' | head -n 1)"
danger_run_id="$(echo "$danger_out" | sed -n 's/^RUN_ID=//p' | head -n 1)"
danger_prompt_file="$danger_run_dir/$danger_run_id.prompt.txt"
[[ ! -e "$probe_backtick" ]]
[[ ! -e "$probe_dollar" ]]
[[ -f "$danger_prompt_file" ]]
rg -F -q -- "$probe_backtick" "$danger_prompt_file"
rg -F -q -- "$probe_dollar" "$danger_prompt_file"

python3 - "$arg_log" <<'PY'
import sys

args = [line.rstrip("\n") for line in open(sys.argv[1], encoding="utf-8")]
if "--ephemeral" not in args:
    raise SystemExit(f"--ephemeral not found in args: {args}")
try:
    idx = args.index("-s")
except ValueError as exc:
    raise SystemExit(f"-s not found in args: {args}") from exc
if idx + 1 >= len(args):
    raise SystemExit(f"-s has no value in args: {args}")
if args[idx + 1] != "read-only":
    raise SystemExit(f"expected read-only sandbox, got: {args[idx + 1]!r}")
PY

result_json="$(echo "$out" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
[[ -f "$result_json" ]]
python3 - "$result_json" <<'PY'
import json
import sys

obj = json.load(open(sys.argv[1], encoding="utf-8"))
assert obj.get("child_sandbox_mode") == "read-only", obj
assert obj.get("child_files_touched") == "none", obj
assert obj.get("child_overlap") == "none", obj
assert obj.get("child_checks") == "none", obj
assert obj.get("child_report_missing_fields") == [], obj
assert obj.get("read_only_policy_enforced") is True, obj
assert obj.get("read_only_policy_violation") is False, obj
assert obj.get("read_only_policy_note") == "passed", obj
PY

set +e
out_violation="$(FAKE_TOUCH_VIOLATION=1 FAKE_CODEX_ARG_LOG="$arg_log" "$SPAWN" \
  --project-path "$proj" \
  --task "Read-only violation smoke" \
  --iterations 1 \
  --launcher direct \
  --wait \
  --timeout-sec 30 \
  --log-dir "$log_dir" \
  --codex-bin "$fake_codex" \
  --browser-disabled \
  --read-only-task 2>&1)"
st_violation=$?
set -e

[[ "$st_violation" == "47" ]]
echo "$out_violation" | rg -q '^CHILD_SANDBOX_MODE=read-only$'
echo "$out_violation" | rg -q '^CHILD_STATUS=47$'
echo "$out_violation" | rg -q '^CHILD_FILES_TOUCHED=src/violation.txt$'
echo "$out_violation" | rg -q '^CHILD_OVERLAP=none$'
echo "$out_violation" | rg -q '^CHILD_CHECKS=none$'
echo "$out_violation" | rg -q '^CHILD_STATUS_NOTE=read_only_policy_failed$'
echo "$out_violation" | rg -q '^CHILD_RESULT=CHILD_RESULT: read-only sandbox test OK$'

violation_log="$(echo "$out_violation" | sed -n 's/^LOG_FILE=//p' | head -n 1)"
[[ -f "$violation_log" ]]
rg -q 'read_only_policy_check=failed code=47' "$violation_log"

violation_result_json="$(echo "$out_violation" | sed -n 's/^CHILD_RESULT_JSON=//p' | head -n 1)"
[[ -f "$violation_result_json" ]]
python3 - "$violation_result_json" <<'PY'
import json
import sys

obj = json.load(open(sys.argv[1], encoding="utf-8"))
assert obj.get("status") == "E_CHILD_READ_ONLY_VIOLATION", obj
assert obj.get("child_sandbox_mode") == "read-only", obj
assert obj.get("child_files_touched") == "src/violation.txt", obj
assert obj.get("child_overlap") == "none", obj
assert obj.get("child_checks") == "none", obj
assert obj.get("read_only_policy_enforced") is True, obj
assert obj.get("read_only_policy_violation") is True, obj
assert obj.get("read_only_policy_note") == "failed", obj
PY

echo "OK"
