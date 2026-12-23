#!/usr/bin/env bash
#
# Flow mode checks. The te-claude wrapper and temperance-batch are stubs, so
# no provider is reached and nothing is spent.
#
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_root="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$test_root"' EXIT

root="$test_root/site"
run_dir="$test_root/run"
stubs="$test_root/stubs"
export STUB_LOG="$test_root/log"
mkdir -p "$root/flow" "$root/docs" "$root/out" "$stubs" "$STUB_LOG"
graph="$root/flow/graph.json"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    [[ -f "$test_root/out.log" ]] && sed 's/^/    /' "$test_root/out.log" >&2
    exit 1
}

assert_equal() {
    [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"
}

# Latest receipt row for a node must satisfy the filter.
assert_receipt() {
    jq -s -e --arg n "$1" "map(select(.node == \$n)) | last | $2" "$run_dir/receipts.jsonl" >/dev/null \
        || fail "receipt for $1 does not satisfy: $2"
}

te_calls() {
    find "$STUB_LOG" -name 'te-*.args' | wc -l | tr -d ' '
}

# Run bm with the stubs; leaves the exit code in $rc and output in out.log.
bm() {
    rc=0
    MERISTEM_TE_CLAUDE="$stubs/te-claude" MERISTEM_BATCH="$stubs/temperance-batch" \
        "$BASH" "$repo_root/runner/bm.sh" "$@" > "$test_root/out.log" 2>&1 || rc=$?
}

flow() { # command, then extra args
    local cmd="$1"
    shift
    bm "$cmd" --graph "$graph" --root "$root" --run-dir "$run_dir" "$@"
}

# --- stubs -------------------------------------------------------------------

cat > "$stubs/te-claude" <<'STUB'
#!/usr/bin/env bash
# Stands in for the te-claude wrapper: logs its arguments and prints a
# stream-json run shaped by markers in the task text.
printf '%s\n' "$@" > "$STUB_LOG/te-$$.args"
prompt="" prev=""
for a in "$@"; do [[ "$prev" == "-p" ]] && prompt="$a"; prev="$a"; done
read_path="$(printf '%s\n' "$prompt" | sed -n 's/.*READ=\([^ ]*\).*/\1/p' | head -1)"
len="$(printf '%s\n' "$prompt" | sed -n 's/.*LEN=\([0-9]*\).*/\1/p' | head -1)"
len="${STUB_LEN:-${len:-1200}}"
if [[ -n "$read_path" ]]; then
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"%s"}}]}}\n' "$read_path"
    sleep 1
    touch "$STUB_LOG/survived-$(basename "$read_path")"
fi
body="$(head -c "$len" /dev/zero | tr '\0' 'x')"
printf '{"type":"result","subtype":"success","is_error":false,"num_turns":7,"total_cost_usd":0.42,"modelUsage":{"stub-model":{}},"result":"# Doc\\n%s"}\n' "$body"
STUB

cat > "$stubs/temperance-batch" <<'STUB'
#!/usr/bin/env bash
# Stands in for temperance-batch --dry-run: one classification line per task.
printf '%s\n' "$*" >> "$STUB_LOG/batch.calls"
tasks="" prev=""
for a in "$@"; do [[ "$prev" == "--tasks" ]] && tasks="$a"; prev="$a"; done
jq -r '.[].id' "$tasks" | while IFS= read -r id; do
    if [[ "${STUB_BATCH:-unavailable}" == "accept" ]]; then echo "$id omniroute noesis-a"; else echo "$id unavailable"; fi
done
STUB
chmod +x "$stubs/te-claude" "$stubs/temperance-batch"

# --- fixture: eight waves, two of them chained sub-waves ----------------------

cat > "$graph" <<'JSON'
{
  "meta": {
    "name": "synthetic-flow",
    "version": "0.0.1",
    "phases": [
      {"id": "wave-0", "title": "Admit", "mode": "in-session"},
      {"id": "wave-1", "title": "Inventory", "mode": "workers"},
      {"id": "wave-2a", "title": "Foundation one", "mode": "workers"},
      {"id": "wave-2b", "title": "Foundation two", "mode": "workers"},
      {"id": "wave-3", "title": "Dropped", "mode": "superseded"},
      {"id": "wave-8", "title": "Close", "mode": "workers"},
      {"id": "wave-9", "title": "After close", "mode": "workers"},
      {"id": "wave-10", "title": "Tenth", "mode": "workers"}
    ]
  },
  "nodes": [
    {"id": "wave-0/prep", "phase": "wave-0", "kind": "in-session", "outputs": ["docs/prep.md"], "status": "done"},
    {"id": "gate-admit", "phase": "wave-0", "kind": "gate", "title": "Admission", "status": "answered"},
    {"id": "wave-1/a", "phase": "wave-1", "kind": "worker", "inputs": ["flow/wave-1.tasks.json"], "outputs": ["out/a.md"], "status": "success"},
    {"id": "wave-1/b", "phase": "wave-1", "kind": "worker", "inputs": ["flow/wave-1.tasks.json"], "outputs": ["out/b.md"], "status": "success"},
    {"id": "gate-one", "phase": "wave-1", "kind": "gate", "title": "First review", "status": "answered"},
    {"id": "wave-2a/c", "phase": "wave-2a", "kind": "worker", "inputs": null, "outputs": ["out/c.md"], "status": "success"},
    {"id": "wave-2b/d", "phase": "wave-2b", "kind": "worker", "inputs": null, "outputs": ["out/d.md"], "status": "success"},
    {"id": "wave-3/old", "phase": "wave-3", "kind": "worker", "inputs": null, "outputs": ["out/old.md"], "status": "not run, superseded"},
    {"id": "wave-8/z", "phase": "wave-8", "kind": "worker", "inputs": null, "outputs": ["out/z.md"], "status": "success"},
    {"id": "wave-9/y", "phase": "wave-9", "kind": "worker", "inputs": null, "outputs": ["out/y.md"], "status": "success"},
    {"id": "wave-10/x", "phase": "wave-10", "kind": "worker", "inputs": null, "outputs": ["out/x.md"], "status": "success"}
  ],
  "edges": [
    {"from": "wave-0/prep", "to": "gate-admit", "kind": "review"},
    {"from": "gate-admit", "to": "wave-1/a", "kind": "admits"},
    {"from": "gate-admit", "to": "wave-1/b", "kind": "admits"},
    {"from": "wave-1/a", "to": "gate-one", "kind": "review"},
    {"from": "wave-1/b", "to": "gate-one", "kind": "review"},
    {"from": "gate-one", "to": "wave-2a/c", "kind": "admits"},
    {"from": "wave-2a/c", "to": "wave-2b/d", "kind": "feeds"}
  ]
}
JSON

printf 'Shared rule: read-only.\n' > "$root/flow/PREAMBLE.md"
printf 'a\n' > "$root/docs/a.md"
printf 'inside\n' > "$root/docs/inside.md"
printf 'secret\n' > "$root/secret.md"

cat > "$root/flow/wave-1.tasks.json" <<JSON
[
  {"id": "a", "task": "Write doc A. LEN=1200", "files": ["docs/a.md"], "budget_usd": 2},
  {"id": "b", "task": "Write doc B. LEN=1200 READ=$root/docs/inside.md", "files": ["docs/"]}
]
JSON
printf '[{"id": "c", "task": "Write doc C. LEN=40", "files": ["out/a.md"]}]\n' > "$root/flow/wave-2a.tasks.json"
printf '[{"id": "d", "task": "Write doc D. LEN=1500 READ=%s/secret.md", "files": ["out/c.md"]}]\n' "$root" > "$root/flow/wave-2b.tasks.json"
printf '[{"id": "old", "task": "Dropped work. LEN=1500", "files": ["docs/a.md"]}]\n' > "$root/flow/wave-3.tasks.json"
printf '[{"id": "z", "task": "Close. LEN=1500", "files": ["docs/a.md"], "budget_usd": 0.5}]\n' > "$root/flow/wave-8.tasks.json"
printf '[{"id": "y", "task": "No file list. LEN=1500", "starts_with": "# Title"}]\n' > "$root/flow/wave-9.tasks.json"
printf '[{"id": "x", "task": "Tenth. LEN=1500", "files": ["docs/a.md"]}]\n' > "$root/flow/wave-10.tasks.json"

# --- 1. plan and resume exist, exit 0 on a dry run, and start nothing ---------

flow plan --waves 0-1 --dry-run
assert_equal "$rc" 0 'plan dry run exit code'
grep -q 'wave-1  Inventory  \[workers\]  HELD' "$test_root/out.log" || fail 'plan does not show wave-1 held'
flow resume --waves 0-1 --dry-run
assert_equal "$rc" 0 'resume dry run exit code'
grep -q '^Resume point: wave-0$' "$test_root/out.log" || fail 'resume does not name the resume point'
[[ ! -e "$run_dir" ]] || fail 'a dry run wrote run state'
assert_equal "$(te_calls)" 0 'a dry run started a worker'
[[ ! -e "$STUB_LOG/batch.calls" ]] || fail 'a dry run called temperance-batch'

# The brand-config form of both commands also runs instead of exiting 127.
mkdir -p "$test_root/brand"
printf 'name: Synthetic Test\n' > "$test_root/brand/brand-config.yaml"
bm plan --config "$test_root/brand/brand-config.yaml"
assert_equal "$rc" 0 'plan --config exit code'
bm resume --config "$test_root/brand/brand-config.yaml" --dry-run
assert_equal "$rc" 0 'resume --config exit code'
bm checkpoint --config "$test_root/brand/brand-config.yaml"
assert_equal "$rc" 1 'a command with no script must fail cleanly, not exit 127'

# --- 2. the graph supplies the wave list: any count, chained sub-waves -------

waves_for() {
    jq -L "$repo_root/runner/lib" -r --arg spec "$1" 'include "flow"; select_waves($spec) | join(" ")' "$graph"
}
assert_equal "$(waves_for all | wc -w | tr -d ' ')" 8 'wave count comes from the graph'
assert_equal "$(waves_for 0-1)" 'wave-0 wave-1' 'numeric range'
assert_equal "$(waves_for 2)" 'wave-2a wave-2b' 'a number selects its sub-waves'
assert_equal "$(waves_for 2b-9)" 'wave-2b wave-3 wave-8 wave-9' 'range from a sub-wave past wave 7'
assert_equal "$(waves_for 10,2a)" 'wave-2a wave-10' 'comma list keeps graph order'
flow plan --wave-count 2 --dry-run
grep -q '^Waves: 2 selected of 8: wave-0, wave-1$' "$test_root/out.log" || fail '--wave-count did not limit the waves'
flow plan --waves 7 --dry-run
assert_equal "$rc" 1 'a wave that is not in the graph must be rejected'

# --- 3. a wave is held until its gate has a recorded answer -------------------

flow launch --waves 1
assert_equal "$rc" 3 'wave-1 must be held while gate-admit is open'
assert_equal "$(te_calls)" 0 'a held wave started a worker'
flow gate --gate gate-admit --answer 'Go ahead'
assert_equal "$rc" 0 'recording a gate answer'
jq -e '.["gate-admit"].answer == "Go ahead"' "$run_dir/gates.json" >/dev/null || fail 'gate answer not recorded'
assert_receipt wave-0/prep '.status == "done" and .pool == "native session"'

# --- 4. batch refusal falls back to te-claude; cap, file list, receipt row ----

flow launch --waves 1 --route auto
assert_equal "$rc" 3 'wave-1 finishes its workers, then waits at gate-one'
assert_equal "$(te_calls)" 2 'both wave-1 workers ran through the wrapper'
assert_receipt wave-1/a '.status == "success" and .cost_usd == 0.42 and .turns == 7 and .pool == "noesis-a" and .model == "stub-model" and .cap_usd == 2'
assert_receipt wave-1/a '.route | test("te-claude") and test("unavailable")'
grep -q '| a | success | 0.42 | 7 | noesis-a |' "$run_dir/RECEIPTS.md" || fail 'no receipt table row for worker a'
a_args="$(grep -l 'Write doc A' "$STUB_LOG"/te-*.args)"
for want in '--pool' 'noesis-a' '--max-budget-usd' '2' '--tools' 'Read,Grep,Glob' '--strict-mcp-config'; do
    grep -qxF -- "$want" "$a_args" || fail "worker a was not launched with $want"
done
grep -q 'last message must be the whole document' "$a_args" || fail 'worker was not told the final-message rule'
grep -q '^- docs/a.md$' "$a_args" || fail 'worker was not given its named file list'
[[ -s "$run_dir/wave-1/a.md" ]] || fail 'worker a document was not filed'
# b read a file inside its named directory, so it was left to finish.
[[ -e "$STUB_LOG/survived-inside.md" ]] || fail 'a read inside the file list stopped the worker'
assert_receipt wave-1/b '.status == "success"'

# --- 5. a short final message is rejected, not filed --------------------------

flow gate --gate gate-one --answer 'Approved'
flow launch --waves 2a
assert_equal "$(wc -l < "$STUB_LOG/batch.calls" | tr -d ' ')" 1 'the default route must not consult temperance-batch'
assert_equal "$rc" 1 'a worker with a short reply fails its wave'
assert_receipt wave-2a/c '.status == "rejected_short_reply" and .chars < 800'
[[ ! -e "$run_dir/wave-2a/c.md" ]] || fail 'a short reply was filed as the document'
[[ -s "$run_dir/wave-2a/c.rejected.md" ]] || fail 'the rejected reply was not kept aside'

# --- 6. a chained sub-wave waits for the sub-wave that feeds it ---------------

before="$(te_calls)"
flow launch --waves 2b
assert_equal "$rc" 3 'wave-2b must be held until wave-2a/c files a document'
assert_equal "$(te_calls)" "$before" 'a held sub-wave started a worker'
STUB_LEN=1500 flow launch --waves 2a
assert_equal "$rc" 0 'the rerun of wave-2a completes it'
assert_receipt wave-2a/c '.status == "success"'

# --- 7. a worker that reads past its named file list is stopped ---------------

flow launch --waves 2b
assert_equal "$rc" 1 'a stopped worker fails its wave'
assert_receipt wave-2b/d '.status == "stopped_outside_file_list" and (.note | test("secret.md"))'
[[ ! -e "$STUB_LOG/survived-secret.md" ]] || fail 'the worker kept running after reading outside its file list'
[[ ! -e "$run_dir/wave-2b/d.md" ]] || fail 'a stopped worker filed a document'

# --- 8. superseded outputs are not run and not consumed -----------------------

before="$(te_calls)"
flow launch --waves 3
assert_equal "$rc" 0 'a wave of superseded nodes is skipped'
assert_equal "$(te_calls)" "$before" 'a superseded node was dispatched'
flow supersede --node wave-2a/c --reason 'direction changed'
assert_equal "$rc" 0 'marking a node superseded'
flow launch --waves 2b
assert_equal "$rc" 1 'a task that names a superseded output fails its wave'
assert_receipt wave-2b/d '.status == "refused_superseded_input" and (.note | test("out/c.md"))'
assert_equal "$(te_calls)" "$before" 'a worker was started on a superseded input'

# --- 9. refusals before spend: cap floor, no file list, batch acceptance ------

flow launch --waves 8
assert_equal "$rc" 1 'a cap under the floor fails the wave'
assert_receipt wave-8/z '.status == "refused_cap_below_floor"'
flow launch --waves 9
assert_receipt wave-9/y '.status == "refused_no_file_list"'
STUB_BATCH=accept flow launch --waves 9 --allow-unlisted --route auto
assert_receipt wave-9/y '.status == "held_batch_accepted"'
assert_equal "$(te_calls)" "$before" 'a refused or held task reached a worker'
flow launch --waves 9 --allow-unlisted
assert_equal "$(te_calls)" "$((before + 1))" 'the default te-claude route runs the worker'
assert_receipt wave-9/y '.status == "rejected_first_line" and .route == "te-claude (direct)"'
grep -qxF 'Bash(ls:*)' "$(grep -l 'No file list' "$STUB_LOG"/te-*.args)" || fail 'an unlisted task did not get the broad read-only tools'

printf 'runner flow tests passed\n'
