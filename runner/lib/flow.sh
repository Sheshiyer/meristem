#!/usr/bin/env bash
#
# Meristem flow mode: run a recorded flow graph (waves, chained sub-waves,
# gates) with read-only workers. Source after lib/common.sh.
#
# Workers go through the te-claude wrapper on a recorded pool. Nothing here
# starts a bridge, proxy or daemon. Works under Bash 3.2.
#
# shellcheck shell=bash

FLOW_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

FLOW_GRAPH=""
FLOW_ROOT=""
FLOW_RUN=""
FLOW_GDIR_REL=""
FLOW_WAVES="all"
FLOW_WAVE_COUNT=0
FLOW_DRY=false
FLOW_POOL="${MERISTEM_POOL:-noesis-a}"
FLOW_BUDGET="${MERISTEM_CAP_USD:-3}"
FLOW_FLOOR="${MERISTEM_MIN_CAP_USD:-1}"
FLOW_CONCURRENCY=4
FLOW_ROUTE="te-claude"
FLOW_ALLOW_UNLISTED=false
FLOW_MIN_CHARS="${MERISTEM_MIN_REPLY_CHARS:-800}"
FLOW_ADD_DIRS=()
FLOW_GATE=""
FLOW_ANSWER=""
FLOW_NODE=""
FLOW_REASON=""
FLOW_FORCE=false
FLOW_CFG=""

FLOW_EXIT_HELD=3

flow_usage() {
    cat <<EOF
Flow mode: run a recorded flow graph.

    bm plan      --graph <graph.json> [--waves <spec>] [--dry-run]
    bm resume    --graph <graph.json> [--waves <spec>] [--dry-run]
    bm launch    --graph <graph.json> [--waves <spec>] [--dry-run]
    bm gate      --graph <graph.json> --gate <id> --answer <text> [--force]
    bm done      --graph <graph.json> --node <id> [--reason <text>]
    bm supersede --graph <graph.json> --node <id> --reason <text>

Options:
    --waves <spec>      all | 2 | 2a | 0-1 | 2a-3b | 0,1,2a (default: all)
    --wave-count <n>    Keep only the first n selected waves
    --root <dir>        Root that the graph's paths are relative to (default: its git root)
    --run-dir <dir>     Where receipts, gate answers and replies are kept
    --pool <name>       te-claude pool recorded on every receipt (default: noesis-a)
    --budget <usd>      Dollar cap per worker (default: 3; floor: 1)
    --concurrency <n>   Workers at once (default: 4)
    --route <mode>      te-claude (default) | auto (ask temperance-batch first and
                        fall back to te-claude when it refuses a task)
    --min-chars <n>     Shortest reply accepted as a document (default: 800)
    --allow-unlisted    Run a task that names no files with the broad read-only tools
    --add-dir <dir>     Extra readable directory for unlisted tasks (repeatable)
    --dry-run           Print only; write nothing and start no worker

Exit: 0 done, 1 failed, 3 held at a gate or an unfinished sub-wave.
EOF
}

flow_parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --graph) FLOW_GRAPH="$2"; shift 2 ;;
            --root) FLOW_ROOT="$2"; shift 2 ;;
            --run-dir) FLOW_RUN="$2"; shift 2 ;;
            --waves) FLOW_WAVES="$2"; shift 2 ;;
            --wave-count) FLOW_WAVE_COUNT="$2"; shift 2 ;;
            --pool) FLOW_POOL="$2"; shift 2 ;;
            --budget) FLOW_BUDGET="$2"; shift 2 ;;
            --concurrency) FLOW_CONCURRENCY="$2"; shift 2 ;;
            --route) FLOW_ROUTE="$2"; shift 2 ;;
            --min-chars) FLOW_MIN_CHARS="$2"; shift 2 ;;
            --add-dir) FLOW_ADD_DIRS+=("$2"); shift 2 ;;
            --gate) FLOW_GATE="$2"; shift 2 ;;
            --answer) FLOW_ANSWER="$2"; shift 2 ;;
            --node) FLOW_NODE="$2"; shift 2 ;;
            --reason) FLOW_REASON="$2"; shift 2 ;;
            --allow-unlisted) FLOW_ALLOW_UNLISTED=true; shift ;;
            --force) FLOW_FORCE=true; shift ;;
            --dry-run) FLOW_DRY=true; shift ;;
            --non-interactive) shift ;;
            -h|--help) flow_usage; exit 0 ;;
            *) die "Unknown option: $1" ;;
        esac
    done

    require_cmd jq
    [[ -n "$FLOW_GRAPH" ]] || die "Missing required option: --graph"
    require_file "$FLOW_GRAPH" "flow graph"
    jq -e '(.nodes | type == "array") and (.edges | type == "array")' "$FLOW_GRAPH" >/dev/null 2>&1 \
        || die "Not a flow graph (needs nodes and edges): $FLOW_GRAPH"

    local gdir
    gdir="$(cd "$(dirname "$FLOW_GRAPH")" && pwd -P)"
    FLOW_GRAPH="$gdir/$(basename "$FLOW_GRAPH")"

    if [[ -z "$FLOW_ROOT" ]]; then
        FLOW_ROOT="$(git -C "$gdir" rev-parse --show-toplevel 2>/dev/null || true)"
        [[ -n "$FLOW_ROOT" ]] || FLOW_ROOT="$gdir"
    fi
    require_dir "$FLOW_ROOT" "flow root"
    FLOW_ROOT="$(cd "$FLOW_ROOT" && pwd -P)"

    case "$gdir" in
        "$FLOW_ROOT") FLOW_GDIR_REL="." ;;
        "$FLOW_ROOT"/*) FLOW_GDIR_REL="${gdir#"$FLOW_ROOT"/}" ;;
        *) FLOW_GDIR_REL="$gdir" ;;
    esac

    if [[ -z "$FLOW_RUN" ]]; then
        FLOW_RUN="${MERISTEM_RUN_DIR:-$FLOW_ROOT/.meristem/runs/$(jq -r '.meta.name // "flow"' "$FLOW_GRAPH")}"
    fi

    local n
    for n in "$FLOW_BUDGET" "$FLOW_FLOOR"; do
        [[ "$n" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "Not a dollar amount: $n"
    done
    for n in "$FLOW_WAVE_COUNT" "$FLOW_CONCURRENCY" "$FLOW_MIN_CHARS"; do
        [[ "$n" =~ ^[0-9]+$ ]] || die "Not a whole number: $n"
    done
    [[ "$FLOW_CONCURRENCY" -ge 1 ]] || die "--concurrency must be at least 1"
    [[ "$FLOW_ROUTE" == "auto" || "$FLOW_ROUTE" == "te-claude" ]] || die "--route must be auto or te-claude"
    # Session startup alone costs about \$0.38, so a cap under the floor cannot finish.
    jq -e -n --argjson b "$FLOW_BUDGET" --argjson f "$FLOW_FLOOR" '$b >= $f' >/dev/null \
        || die "--budget $FLOW_BUDGET is under the \$$FLOW_FLOOR floor per worker"

    FLOW_CFG="$(jq -c -n \
        --arg pool "$FLOW_POOL" --arg route "$FLOW_ROUTE" --arg root "$FLOW_ROOT" --arg home "$HOME" \
        --argjson budget "$FLOW_BUDGET" --argjson floor "$FLOW_FLOOR" --argjson conc "$FLOW_CONCURRENCY" \
        --argjson min_chars "$FLOW_MIN_CHARS" --argjson allow_unlisted "$FLOW_ALLOW_UNLISTED" \
        '{pool:$pool, route:$route, root:$root, home:$home, budget:$budget, floor:$floor,
          conc:$conc, min_chars:$min_chars, allow_unlisted:$allow_unlisted}')"
}

flow_jq() {
    jq -L "$FLOW_LIB" "$@"
}

flow_abs() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        "~/"*) printf '%s\n' "$HOME/${1#"~/"}" ;;
        *) printf '%s\n' "$FLOW_ROOT/$1" ;;
    esac
}

# -----------------------------------------------------------------------------
# Wave list and run-state view
# -----------------------------------------------------------------------------

flow_selected_waves() {
    local out
    if out="$(flow_jq -r --arg spec "$FLOW_WAVES" --argjson count "$FLOW_WAVE_COUNT" \
        'include "flow"; select_waves($spec) | (if $count > 0 then .[:$count] else . end) | .[]' \
        "$FLOW_GRAPH" 2>&1)" && [[ -n "$out" ]]; then
        printf '%s\n' "$out"
    else
        die "Invalid --waves '$FLOW_WAVES' for this graph: ${out:-no wave selected}"
    fi
}

# {"<task list path>#<task id>": task} for every worker's task list that exists.
flow_tasks_json() {
    local rels rel abs out='{}'
    rels="$(jq -r --arg gdir "$FLOW_GDIR_REL" '
        [ .nodes[] | select(.kind == "worker")
          | (((.inputs // []) | map(select(endswith(".tasks.json"))) | first)
             // ($gdir + "/" + .phase + ".tasks.json")) ] | unique | .[]' "$FLOW_GRAPH")"
    while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        abs="$(flow_abs "$rel")"
        [[ -f "$abs" ]] || continue
        out="$(jq -c --arg rel "$rel" --argjson acc "$out" \
            '$acc + (map({key: ($rel + "#" + .id), value: .}) | from_entries)' "$abs")" \
            || die "Invalid task list: $abs"
    done <<< "$rels"
    printf '%s\n' "$out"
}

flow_view() {
    local gates='{}' sup='{}' receipts='[]' tasks
    [[ -f "$FLOW_RUN/gates.json" ]] && gates="$(cat "$FLOW_RUN/gates.json")"
    [[ -f "$FLOW_RUN/superseded.json" ]] && sup="$(cat "$FLOW_RUN/superseded.json")"
    [[ -f "$FLOW_RUN/receipts.jsonl" ]] && receipts="$(jq -s -c '.' "$FLOW_RUN/receipts.jsonl")"
    tasks="$(flow_tasks_json)" || exit 1
    flow_jq -c --argjson gates "$gates" --argjson sup "$sup" --argjson receipts "$receipts" \
        --argjson tasks "$tasks" --arg gdir "$FLOW_GDIR_REL" \
        'include "flow"; view($gates; $sup; $receipts; $tasks; $gdir)' "$FLOW_GRAPH"
}

flow_waves_json() {
    printf '%s\n' "$1" | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

flow_plan_text() { # view waves
    flow_jq -r --argjson sel "$(flow_waves_json "$2")" --argjson cfg "$FLOW_CFG" \
        'include "flow"; plan_text($sel; $cfg)' <<< "$1"
}

# -----------------------------------------------------------------------------
# Run state: receipts, gates, superseded nodes
# -----------------------------------------------------------------------------

flow_state_init() {
    mkdir -p "$FLOW_RUN"
    chmod 700 "$FLOW_RUN"
    [[ -f "$FLOW_RUN/gates.json" ]] || printf '{}\n' > "$FLOW_RUN/gates.json"
    [[ -f "$FLOW_RUN/superseded.json" ]] || printf '{}\n' > "$FLOW_RUN/superseded.json"
    [[ -f "$FLOW_RUN/receipts.jsonl" ]] || : > "$FLOW_RUN/receipts.jsonl"
    if [[ ! -f "$FLOW_RUN/RECEIPTS.md" ]]; then
        cat > "$FLOW_RUN/RECEIPTS.md" <<EOF
# Receipts: $(jq -r '.meta.name // "flow"' "$FLOW_GRAPH")

One row per node, written as it finishes. Pool is the pool the worker was
launched on; model is what its receipt reported.

| Finished (UTC) | Wave | Node | Status | Cost USD | Turns | Pool | Model | Route | Note |
|---|---|---|---|---|---|---|---|---|---|
EOF
    fi
}

# One row per finished node, appended the moment it finishes.
# args: wave node status cost turns pool model route cap chars note
flow_receipt() {
    local row
    row="$(jq -c -n \
        --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg wave "$1" --arg node "$2" --arg status "$3" \
        --arg cost "$4" --arg turns "$5" --arg pool "$6" --arg model "$7" --arg route "$8" \
        --arg cap "$9" --arg chars "${10}" --arg note "${11}" '
        def num: if . == "" then null else tonumber end;
        def str: if . == "" then null else . end;
        {at:$at, wave:$wave, node:$node, status:$status, cost_usd:($cost|num), turns:($turns|num),
         pool:($pool|str), model:($model|str), route:($route|str), cap_usd:($cap|num),
         chars:($chars|num), note:($note|str)}')" || return 1
    printf '%s\n' "$row" >> "$FLOW_RUN/receipts.jsonl"
    printf '%s\n' "$row" | jq -r '
        "| \(.at) | \(.wave) | \(.node | split("/") | last) | \(.status) | \(.cost_usd // "-") | \(.turns // "-") | \(.pool // "-") | \(.model // "-") | \(.route // "-") | \((.note // "") | gsub("[|\n]"; " ")) |"' \
        >> "$FLOW_RUN/RECEIPTS.md"
}

flow_node_field() { # view node-id jq-path
    jq -r --arg id "$2" ".nodes[] | select(.id == \$id) | $3" <<< "$1"
}

flow_cmd_gate() {
    [[ -n "$FLOW_GATE" ]] || die "Missing required option: --gate"
    [[ -n "$FLOW_ANSWER" ]] || die "Missing required option: --answer"
    local view kind
    view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
    kind="$(flow_node_field "$view" "$FLOW_GATE" '.kind')"
    [[ "$kind" == "gate" ]] || die "Not a gate in this graph: $FLOW_GATE"

    # The founder cannot answer a gate about documents that were never filed.
    local unfinished
    unfinished="$(jq -r --arg g "$FLOW_GATE" '
        . as $v
        | ([ .edges[] | select(.kind == "review" and .to == $g) | .from ]
           + ([ .nodes[] | select(.id == $g) | (.inputs // [])[] ])) | unique
        | map(. as $id | $v.nodes[] | select(.id == $id and .kind == "worker"
              and (.x.state == "pending" or .x.state == "retry")) | .id) | .[]' <<< "$view")"
    if [[ -n "$unfinished" && "$FLOW_FORCE" != "true" ]]; then
        log_error "Gate $FLOW_GATE reviews workers that have not finished:"
        printf '  %s\n' $unfinished >&2
        die "Run them first, or pass --force to record the answer anyway"
    fi

    flow_state_init
    json_update "$FLOW_RUN/gates.json" '.[$g] = {answer: $a, at: $at}' \
        --arg g "$FLOW_GATE" --arg a "$FLOW_ANSWER" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    # The answer attests the in-session work the gate reviews.
    local wave node
    while IFS=$'\t' read -r wave node; do
        [[ -n "$node" ]] || continue
        flow_receipt "$wave" "$node" "done" "" "" "native session" "" "in-session" "" "" "attested by $FLOW_GATE"
    done <<< "$(jq -r --arg g "$FLOW_GATE" '
        . as $v
        | [ .edges[] | select(.kind == "review" and .to == $g) | .from ] | unique
        | map(. as $id | $v.nodes[] | select(.id == $id and .kind == "in-session" and .x.state == "pending")
              | "\(.phase)\t\(.id)") | .[]' <<< "$view")"

    log_success "Gate $FLOW_GATE answered"
}

flow_cmd_done() {
    [[ -n "$FLOW_NODE" ]] || die "Missing required option: --node"
    local view kind wave
    view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
    kind="$(flow_node_field "$view" "$FLOW_NODE" '.kind')"
    [[ "$kind" == "in-session" ]] || die "Only in-session nodes are marked done by hand: $FLOW_NODE"
    wave="$(flow_node_field "$view" "$FLOW_NODE" '.phase')"
    flow_state_init
    flow_receipt "$wave" "$FLOW_NODE" "done" "" "" "native session" "" "in-session" "" "" "$FLOW_REASON"
    log_success "Recorded done: $FLOW_NODE"
}

flow_cmd_supersede() {
    [[ -n "$FLOW_NODE" ]] || die "Missing required option: --node"
    [[ -n "$FLOW_REASON" ]] || die "Missing required option: --reason"
    local view kind wave
    view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
    kind="$(flow_node_field "$view" "$FLOW_NODE" '.kind')"
    [[ "$kind" == "worker" || "$kind" == "in-session" ]] || die "Not a worker or in-session node: $FLOW_NODE"
    wave="$(flow_node_field "$view" "$FLOW_NODE" '.phase')"
    flow_state_init
    json_update "$FLOW_RUN/superseded.json" '.[$n] = {reason: $r, at: $at}' \
        --arg n "$FLOW_NODE" --arg r "$FLOW_REASON" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    flow_receipt "$wave" "$FLOW_NODE" "superseded" "" "" "" "" "" "" "" "$FLOW_REASON"
    log_success "Superseded: $FLOW_NODE (its outputs are blocked until a later node replaces them)"
}

# -----------------------------------------------------------------------------
# Route: temperance-batch first, te-claude when it refuses
# -----------------------------------------------------------------------------

# Writes "<id>\t<fallback|accepted>\t<detail>" per job. The batch router is only
# asked to classify (its --dry-run); it never runs a worker from here.
flow_route_wave() { # jobs-file routes-file dir
    local jobs="$1" routes="$2" dir="$3"
    local batch="${MERISTEM_BATCH:-temperance-batch}"
    local id out="" rc=0 line reason=""
    : > "$routes"

    if [[ "$FLOW_ROUTE" == "te-claude" ]]; then
        reason="direct"
    elif ! command -v "$batch" >/dev/null 2>&1; then
        reason="temperance-batch not found"
    else
        jq -s '[ .[] | {id: .id, task: .task} ]' "$jobs" > "$dir/.batch-tasks.json"
        if out="$("$batch" --dry-run --tasks "$dir/.batch-tasks.json" --out "$dir/.batch-plan" 2> "$dir/.batch.err")"; then
            :
        else
            rc=$?
            reason="temperance-batch refused (exit $rc)"
        fi
    fi

    while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        if [[ -n "$reason" ]]; then
            printf '%s\tfallback\t%s\n' "$id" "$reason" >> "$routes"
            continue
        fi
        line="$(printf '%s\n' "$out" | awk -v id="$id" '$1 == id { print; exit }')"
        case "$line" in
            "") printf '%s\tfallback\t%s\n' "$id" "temperance-batch gave no route" >> "$routes" ;;
            "$id unavailable"*|"$id skipped:"*)
                printf '%s\tfallback\t%s\n' "$id" "temperance-batch: ${line#"$id "}" >> "$routes" ;;
            *) printf '%s\taccepted\t%s\n' "$id" "${line#"$id "}" >> "$routes" ;;
        esac
    done <<< "$(jq -r '.id' "$jobs")"
}

# -----------------------------------------------------------------------------
# One worker
# -----------------------------------------------------------------------------

# Runs one read-only worker and always writes its receipt row before returning.
flow_run_worker() { # job-json route-detail
    set +e
    local job="$1" route_detail="$2"
    local node id wave cap listed min_chars starts_with format task task_ref
    node="$(jq -r '.node' <<< "$job")"
    id="$(jq -r '.id' <<< "$job")"
    wave="$(jq -r '.wave' <<< "$job")"
    cap="$(jq -r '.cap' <<< "$job")"
    listed="$(jq -r 'if .files == null then "false" else "true" end' <<< "$job")"
    min_chars="$(jq -r '.min_chars' <<< "$job")"
    starts_with="$(jq -r '.starts_with' <<< "$job")"
    format="$(jq -r '.format' <<< "$job")"
    task="$(jq -r '.task' <<< "$job")"
    task_ref="$(jq -r '.task_ref' <<< "$job")"

    local dir="$FLOW_RUN/$wave"
    local route="te-claude ($route_detail)"
    local te="${MERISTEM_TE_CLAUDE:-te-claude}"

    # Named files: a trailing slash or an existing directory allows the tree.
    local allow='[]' p d
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        d=false
        if [[ "$p" == */ || -d "$p" ]]; then d=true; fi
        allow="$(jq -c --arg p "${p%/}" --argjson d "$d" '. + [{path: $p, dir: $d}]' <<< "$allow")"
    done <<< "$(jq -r '.files_abs[]' <<< "$job")"
    local blocked
    blocked="$(jq -c '.blocked_abs' <<< "$job")"

    local preamble prompt=""
    preamble="$(dirname "$(flow_abs "$task_ref")")/PREAMBLE.md"
    [[ -f "$preamble" ]] && prompt="$(cat "$preamble")"$'\n\n'
    prompt+="Your task:"$'\n'"$task"
    if [[ "$listed" == "true" ]]; then
        prompt+=$'\n\n'"Named files. Read only these; the runner stops a worker that reads anything else:"$'\n'
        prompt+="$(jq -r '.files[] | "- " + .' <<< "$job")"
    fi
    prompt+=$'\n\n'"Final message rule: your last message must be the whole document, from its first line to its last. Do not end on a status line, a summary or a part of the document. The runner keeps only your final message and rejects one that is too short."

    local args=(--pool "$FLOW_POOL" -p "$prompt")
    if [[ "$listed" == "true" ]]; then
        args+=(--tools "Read,Grep,Glob" --allowedTools "Read" "Grep" "Glob")
    else
        args+=(--allowedTools "Read" "Grep" "Glob" "Bash(ls:*)" "Bash(du:*)" "Bash(file:*)")
    fi
    local deny=()
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        if [[ -d "$p" ]]; then deny+=("Read(/$p/**)"); else deny+=("Read(/$p)"); fi
    done <<< "$(jq -r '.[]' <<< "$blocked")"
    [[ ${#deny[@]} -gt 0 ]] && args+=(--disallowedTools "${deny[@]}")
    local dirs=()
    if [[ "$listed" == "true" ]]; then
        while IFS= read -r p; do
            [[ -n "$p" ]] && dirs+=("$p")
        done <<< "$(jq -r --arg root "$FLOW_ROOT" '
            [ .[] | select((.path == $root or (.path | startswith($root + "/"))) | not)
              | if .dir then .path else (.path | sub("/[^/]*$"; "")) end ] | unique | .[]' <<< "$allow")"
    else
        dirs=(${FLOW_ADD_DIRS[@]+"${FLOW_ADD_DIRS[@]}"})
    fi
    [[ ${#dirs[@]} -gt 0 ]] && args+=(--add-dir "${dirs[@]}")
    # The host's MCP servers are not read-only and their tool lists cost every
    # worker about 150k input tokens (23 Dec 2026 proof), so workers load none.
    args+=(--strict-mcp-config --no-session-persistence --max-budget-usd "$cap" --output-format stream-json --verbose)

    local stream="$dir/$id.stream.jsonl" fifo="$dir/.$id.fifo"
    rm -f "$fifo" "$dir/$id.md" "$dir/$id.rejected.md" "$dir/$id.json"
    : > "$stream"
    mkfifo "$fifo"
    ( cd "$FLOW_ROOT" && exec "$te" "${args[@]}" ) < /dev/null > "$fifo" 2> "$dir/$id.err" &
    local pid=$! stop="" line v

    # Watch every event; stop the worker at its first read past the named files.
    while IFS= read -r line || [[ -n "$line" ]]; do
        printf '%s\n' "$line" >> "$stream"
        case "$line" in
            *'"tool_use"'*)
                v="$(printf '%s\n' "$line" | flow_jq -r --argjson allow "$allow" --argjson blocked "$blocked" \
                    --arg root "$FLOW_ROOT" --argjson listed "$listed" \
                    'include "flow"; violation($allow; $blocked; $root; $listed)' 2>/dev/null)"
                if [[ -n "$v" ]]; then
                    stop="$v"
                    kill "$pid" 2>/dev/null
                    break
                fi
                ;;
        esac
    done < "$fifo"
    wait "$pid" 2>/dev/null
    local rc=$?
    rm -f "$fifo"

    local result status note="" cost="" turns="" model="" chars=""
    result="$(grep -F '"type":"result"' "$stream" | tail -1)"
    if [[ -n "$stop" ]]; then
        status="stopped_${stop%%$'\t'*}"
        note="stopped at a read of ${stop#*$'\t'}"
        turns="$(grep -c -F '"type":"assistant"' "$stream")"
    elif [[ -z "$result" ]] || ! jq -e '.type == "result"' <<< "$result" >/dev/null 2>&1; then
        status="no_result"
        note="worker exit $rc with no result; see $id.err"
    else
        printf '%s\n' "$result" > "$dir/$id.json"
        cost="$(jq -r '.total_cost_usd // ""' <<< "$result")"
        turns="$(jq -r '.num_turns // ""' <<< "$result")"
        model="$(jq -r '(.modelUsage // {}) | keys | join(",")' <<< "$result")"
        chars="$(jq -r '(.result // "") | length' <<< "$result")"
        if [[ "$(jq -r '.subtype == "success" and (.is_error != true)' <<< "$result")" != "true" ]]; then
            status="$(jq -r '.subtype // "error"' <<< "$result")"
            note="worker did not finish; nothing filed"
        else
            status="$(flow_jq -r --argjson min "$min_chars" --arg sw "$starts_with" --arg fmt "$format" \
                'include "flow"; reply_verdict($min; $sw; $fmt)' <<< "$result")"
            if [[ "$status" == "ok" ]]; then
                status="success"
                jq -r '.result' <<< "$result" > "$dir/$id.md"
            else
                # A successful receipt is not a document: keep the reply aside, file nothing.
                jq -r '.result // ""' <<< "$result" > "$dir/$id.rejected.md"
                note="reply of $chars characters is not the whole document (floor $min_chars); kept as $id.rejected.md"
            fi
        fi
        if [[ -n "$cost" ]] && jq -e -n --argjson c "$cost" --argjson cap "$cap" '$c > $cap' >/dev/null 2>&1; then
            note="${note:+$note; }cost passed the \$$cap cap"
        fi
    fi

    chmod 600 "$dir/$id".* 2>/dev/null
    flow_receipt "$wave" "$node" "$status" "$cost" "$turns" "$FLOW_POOL" "$model" "$route" "$cap" "$chars" "$note"
    log_info "$id  $status  cost=${cost:-?}  turns=${turns:-?}  pool=$FLOW_POOL"
    return 0
}

flow_dispatch_wave() { # wave jobs(one JSON per line)
    local wave="$1" jobs="$2"
    local dir="$FLOW_RUN/$wave"
    mkdir -p "$dir"
    chmod 700 "$dir"
    local runnable="$dir/.jobs.jsonl" routes="$dir/.routes.tsv"
    : > "$runnable"

    # Refusals cost nothing: they are recorded and never reach a worker.
    local job refuse
    while IFS= read -r job; do
        [[ -n "$job" ]] || continue
        refuse="$(jq -r '.refuse.status // ""' <<< "$job")"
        if [[ -n "$refuse" ]]; then
            flow_receipt "$wave" "$(jq -r '.node' <<< "$job")" "$refuse" "" "" "" "" "" \
                "$(jq -r '.cap' <<< "$job")" "" "$(jq -r '.refuse.note' <<< "$job")"
            log_warn "$(jq -r '.id' <<< "$job")  $refuse  $(jq -r '.refuse.note' <<< "$job")"
        else
            printf '%s\n' "$job" >> "$runnable"
        fi
    done <<< "$jobs"
    [[ -s "$runnable" ]] || return 0

    command -v "${MERISTEM_TE_CLAUDE:-te-claude}" >/dev/null 2>&1 \
        || die "te-claude wrapper not found; workers are dispatched only through it"

    flow_route_wave "$runnable" "$routes" "$dir"

    local id decision detail running=0
    while IFS= read -r job; do
        [[ -n "$job" ]] || continue
        id="$(jq -r '.id' <<< "$job")"
        decision="$(awk -F '\t' -v id="$id" '$1 == id { print $2; exit }' "$routes")"
        detail="$(awk -F '\t' -v id="$id" '$1 == id { print $3; exit }' "$routes")"
        if [[ "$decision" == "accepted" ]]; then
            # temperance-batch has no dollar cap or read-only tool list, so an
            # accepted task is held rather than run without them.
            flow_receipt "$wave" "$(jq -r '.node' <<< "$job")" "held_batch_accepted" "" "" "" "" \
                "temperance-batch ($detail)" "$(jq -r '.cap' <<< "$job")" "" \
                "batch accepted but cannot enforce the cap or file list; rerun without --route auto"
            log_warn "$id  held: temperance-batch accepted it ($detail); rerun without --route auto"
            continue
        fi
        ( flow_run_worker "$job" "$detail" ) < /dev/null &
        running=$((running + 1))
        if [[ "$running" -ge "$FLOW_CONCURRENCY" ]]; then
            wait || true
            running=0
        fi
    done < "$runnable"
    wait || true
}

# -----------------------------------------------------------------------------
# Commands
# -----------------------------------------------------------------------------

flow_cmd_plan() {
    local waves view text
    waves="$(flow_selected_waves)" || exit 1
    view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
    text="$(flow_plan_text "$view" "$waves")"
    printf '%s\n' "$text"
    if [[ "$FLOW_DRY" == "true" ]]; then
        log_info "Dry run: nothing written, no worker started"
        return 0
    fi
    flow_state_init
    printf '# Plan\n\nWritten %s\n\n```\n%s\n```\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$text" > "$FLOW_RUN/PLAN.md"
    log_info "Plan written: $FLOW_RUN/PLAN.md"
}

flow_run_waves() { # waves (one per line)
    local waves="$1" wave view holds jobs failed
    flow_state_init
    while IFS= read -r wave; do
        [[ -n "$wave" ]] || continue
        view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
        holds="$(flow_jq -r --arg w "$wave" 'include "flow"; wave_holds($w)[]' <<< "$view")"
        if [[ -n "$holds" ]]; then
            log_warn "$wave is held; no worker started:"
            printf '  %s\n' "$holds" >&2
            return "$FLOW_EXIT_HELD"
        fi

        jobs="$(flow_jq -c --arg w "$wave" --argjson cfg "$FLOW_CFG" 'include "flow"; wave_jobs($w; $cfg)' <<< "$view")"
        if [[ -n "$jobs" ]]; then
            log_info "=== $wave ==="
            flow_dispatch_wave "$wave" "$jobs"
        fi

        view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
        failed="$(flow_jq -r --arg w "$wave" 'include "flow";
            wnodes($w)[] | select(.kind == "worker" and .x.state == "retry")
            | "\(.id)  \(.x.receipt.status)"' <<< "$view")"
        if [[ -n "$failed" ]]; then
            log_error "$wave has workers that did not file a document:"
            printf '  %s\n' "$failed" >&2
            return 1
        fi
        if [[ "$(flow_jq -r --arg w "$wave" 'include "flow"; wave_complete($w)' <<< "$view")" != "true" ]]; then
            log_warn "$wave waits on the session or the founder:"
            flow_jq -r --arg w "$wave" 'include "flow";
                wnodes($w)[] | select(.x.state == "pending" or .x.state == "open")
                | "  \(.kind) \(.id)"' <<< "$view" >&2
            return "$FLOW_EXIT_HELD"
        fi
        log_success "$wave complete"
    done <<< "$waves"
    return 0
}

flow_cmd_launch() {
    if [[ "$FLOW_DRY" == "true" ]]; then
        flow_cmd_plan
        return 0
    fi
    local waves
    waves="$(flow_selected_waves)" || exit 1
    flow_run_waves "$waves"
}

flow_cmd_resume() {
    local waves view point rest
    waves="$(flow_selected_waves)" || exit 1
    view="$(flow_view)" || die "Unable to read the run state in $FLOW_RUN"
    point="$(flow_jq -r --argjson sel "$(flow_waves_json "$waves")" 'include "flow";
        (first($sel[] as $w | select(wave_complete($w) | not) | $w)) // ""' <<< "$view")"
    if [[ -z "$point" ]]; then
        echo "Nothing to resume: every selected wave is complete."
        return 0
    fi
    rest="$(printf '%s\n' "$waves" | awk -v p="$point" '$0 == p { on = 1 } on')"
    echo "Resume point: $point"
    echo ""
    flow_plan_text "$view" "$rest"
    if [[ "$FLOW_DRY" == "true" ]]; then
        log_info "Dry run: nothing written, no worker started"
        return 0
    fi
    flow_run_waves "$rest"
}
