# Meristem flow mode: shared jq definitions.
# Loaded with: jq -L runner/lib 'include "flow"; ...'
#
# A flow graph has meta.phases (ordered waves), nodes (worker, in-session, gate)
# and edges (review, admits, feeds). Run state lives outside the graph: gate
# answers, superseded nodes and one receipt row per finished node.

# --- wave list ---------------------------------------------------------------

def wkey: sub("^wave-"; "");
def wnum: (wkey | capture("^(?<n>[0-9]+)") | .n) // null;
def uniq_keep: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);

# The wave list comes from the graph, never from a fixed count.
def waves: ([.meta.phases[]?.id] + [.nodes[].phase]) | map(select(. != null)) | uniq_keep;

# "2" matches every sub-wave of 2 (2a, 2b); "2a" matches exactly.
def hit($t): if ($t | test("^[0-9]+$")) then wnum == $t else wkey == $t end;

# Spec: all | N | Na | A-B | comma list of those. Result keeps graph order.
def select_waves($spec):
  waves as $all
  | if ($spec == "" or $spec == "all") then $all
    else
      [ $spec | gsub("wave-"; "") | split(",")[] | gsub("\\s"; "") | select(length > 0) ] as $toks
      | [ $toks[] as $t
          | if ($t | test("^[0-9a-z]+-[0-9a-z]+$")) then
              ($t | split("-")) as $ab
              | ([ $all | to_entries[] | select(.value | hit($ab[0])) | .key ] | first) as $i
              | ([ $all | to_entries[] | select(.value | hit($ab[1])) | .key ] | last) as $j
              | if ($i == null or $j == null or $i > $j)
                then error("no waves match the range " + $t)
                else $all[$i:$j + 1][] end
            else
              [ $all[] | select(hit($t)) ] as $m
              | if ($m | length) == 0 then error("no wave matches " + $t) else $m[] end
            end ] as $sel
      | $all | map(select(. as $p | any($sel[]; . == $p)))
    end;

# --- run-state view ----------------------------------------------------------

def npath: sub("^\\./"; "") | sub("/+$"; "");
def abspath($root; $home):
  if startswith("/") then . elif startswith("~/") then $home + .[1:] else $root + "/" + . end;

# Annotate every node with .x = {state, receipt, task, task_ref} and the graph
# with .x.blocked: outputs of superseded nodes that no finished node replaces.
def view($gates; $sup; $receipts; $tasks; $gdir):
  ($receipts | reduce .[] as $r ({}; .[$r.node] = $r)) as $last
  | .nodes |= map(
      . as $n
      | $last[$n.id] as $r
      | (if $n.kind == "worker"
         then ((($n.inputs // []) | map(select(endswith(".tasks.json"))) | first)
               // ($gdir + "/" + $n.phase + ".tasks.json"))
         else null end) as $ref
      | (if $ref == null then null else $tasks[$ref + "#" + ($n.id | split("/") | last)] end) as $task
      | .x = {
          receipt: $r,
          task: $task,
          task_ref: $ref,
          state: (
            if $n.kind == "gate" then
              (if (($gates[$n.id].answer // "") | length) > 0 then "answered" else "open" end)
            elif ($sup[$n.id] != null) or (($n.status // "") | test("superseded|rejected")) then "superseded"
            elif $n.kind == "worker" and $task == null then "notask"
            elif $r == null then "pending"
            elif ($r.status == "success" or $r.status == "done") then "done"
            else "retry" end)
        })
  | ([ .nodes[] | select(.x.state == "superseded") | (.outputs // [])[] ] | unique) as $dead
  | ([ .nodes[] | select(.x.state == "done") | (.outputs // [])[] ] | unique) as $live
  | .x = { blocked: ($dead - $live) };

def wnodes($w): [ .nodes[] | select(.phase == $w) ];

# Why a wave may not start: an admitting gate with no recorded answer, or an
# earlier sub-wave that feeds it and has not finished. A superseded feeder is
# not waited for; its outputs are blocked instead.
def wave_holds($w):
  . as $v
  | [ wnodes($w)[].id ] as $ids
  | ( [ .edges[] | select(.kind == "admits" and (.to as $t | any($ids[]; . == $t))) | .from ] | unique
      | map(. as $gid | $v.nodes[] | select(.id == $gid and .x.state == "open")
            | "gate \(.id) has no recorded answer") )
    + ( [ .edges[] | select(.kind == "feeds" and (.to as $t | any($ids[]; . == $t))
                            and (.from as $f | any($ids[]; . == $f) | not)) | .from ] | unique
        | map(. as $fid | $v.nodes[] | select(.id == $fid and (.x.state == "pending" or .x.state == "retry"))
              | "\(.id) has not finished and feeds this wave") );

def wave_complete($w):
  [ wnodes($w)[] | select(.x.state == "pending" or .x.state == "retry" or .x.state == "open") ] | length == 0;

# --- worker admission --------------------------------------------------------

def blocked_hits($blocked):
  [ (.x.task.files // [])[] | npath as $f | $blocked[] | npath | select(. == $f or ($f | startswith(. + "/"))) ] | unique;

# A worker is refused before any spend when its cap is under the floor, when it
# names no files, or when it names a superseded output.
def refusal($cfg; $blocked):
  (.x.task.budget_usd // $cfg.budget) as $cap
  | if ((.x.task.task // "") | length) == 0 then
      { status: "refused_empty_task", note: "task entry has no text" }
    elif $cap < $cfg.floor then
      { status: "refused_cap_below_floor", note: "cap $\($cap) is under the $\($cfg.floor) floor" }
    elif (.x.task.files == null) and ($cfg.allow_unlisted | not) then
      { status: "refused_no_file_list", note: "task names no files; add a files list or pass --allow-unlisted" }
    elif (blocked_hits($blocked) | length) > 0 then
      { status: "refused_superseded_input", note: ("names a superseded output: " + (blocked_hits($blocked) | join(", "))) }
    else null end;

def wave_jobs($w; $cfg):
  .x.blocked as $blocked
  | wnodes($w)[]
  | select(.kind == "worker" and (.x.state == "pending" or .x.state == "retry"))
  | { node: .id,
      id: (.id | split("/") | last),
      wave: $w,
      task: (.x.task.task // ""),
      task_ref: .x.task_ref,
      cap: (.x.task.budget_usd // $cfg.budget),
      files: (.x.task.files // null),
      files_abs: ((.x.task.files // []) | map(abspath($cfg.root; $cfg.home))),
      blocked_abs: ($blocked | map(abspath($cfg.root; $cfg.home) | sub("/+$"; ""))),
      min_chars: (.x.task.min_chars // $cfg.min_chars),
      starts_with: (.x.task.starts_with // ""),
      format: (.x.task.format // ""),
      refuse: refusal($cfg; $blocked) };

# --- worker stream checks ----------------------------------------------------

def norm($root): (if startswith("/") then . else $root + "/" + . end) | gsub("/+"; "/") | sub("/$"; "");

# Input: one stream-json event. Output: "reason<TAB>path" for the first read
# outside the named file list or inside a superseded output; nothing otherwise.
def violation($allow; $blocked; $root; $listed):
  select(.type == "assistant")
  | [ .message.content[]?
      | select(.type == "tool_use")
      | (if .name == "Read" then (.input.file_path // null)
         elif (.name == "Grep" or .name == "Glob") then (.input.path // $root)
         else empty end)
      | select(. != null)
      | norm($root) ] as $paths
  | first(
      $paths[] as $p
      | if ($p | test("/\\.\\.(/|$)")) then "outside_file_list\t" + $p
        elif any($blocked[]; . == $p or ($p | startswith(. + "/"))) then "superseded_input\t" + $p
        elif $listed and (any($allow[];
               if .dir then (.path == $p or ($p | startswith(.path + "/"))) else .path == $p end) | not)
          then "outside_file_list\t" + $p
        else empty end);

# Input: the result event. The final message must be the whole document.
def reply_verdict($min; $sw; $fmt):
  (.result // "") as $r
  | (($r | split("\n") | map(select(test("\\S"))) | first) // "") as $first
  | if ($r | length) < $min then "rejected_short_reply"
    elif ($sw != "" and ($first | startswith($sw) | not)) then "rejected_first_line"
    elif ($fmt == "json" and (($r | try (fromjson | true) catch false) | not)) then "rejected_invalid_json"
    else "ok" end;

# --- plan text ---------------------------------------------------------------

def worker_line($cfg; $blocked):
  "  worker      \(.id)  \(.x.state)"
  + ( if (.x.state == "pending" or .x.state == "retry") then
        "  cap $\(.x.task.budget_usd // $cfg.budget)"
        + "  files: \(if .x.task.files == null then "none named" else "\(.x.task.files | length) named" end)"
        + (if .x.state == "retry" then "  last: \(.x.receipt.status)" else "" end)
        + (refusal($cfg; $blocked) as $r
           | if $r == null then
               (if .x.task.files == null then "  (runs unlisted: broad read-only tools)" else "" end)
             else "  WILL BE REFUSED: \($r.note)" end)
      elif .x.state == "notask" then "  (no task entry; not dispatched)"
      elif .x.state == "superseded" then "  (not dispatched; outputs blocked)"
      else "" end );

def plan_text($sel; $cfg):
  . as $v
  | "Flow: \($v.meta.name // "unnamed") \($v.meta.version // "")",
    "Waves: \($sel | length) selected of \($v | waves | length): \($sel | join(", "))",
    "Route: " + (if $cfg.route == "te-claude"
                 then "te-claude --pool \($cfg.pool)"
                 else "temperance-batch first (--route auto); when it refuses a task, te-claude --pool \($cfg.pool)" end),
    "Caps: $\($cfg.budget) per worker unless the task sets budget_usd (floor $\($cfg.floor)); "
      + "at most \($cfg.conc) workers at once; replies under \($cfg.min_chars) characters are rejected",
    ( $sel[] as $w
      | (($v.meta.phases // []) | map(select(.id == $w)) | first) as $ph
      | ($v | wave_holds($w)) as $holds
      | "",
        ("\($w)  \($ph.title // "")  [\($ph.mode // "workers")]  "
          + (if ($v | wave_complete($w)) then "complete"
             elif ($holds | length) > 0 then "HELD"
             else "ready" end)),
        ($holds[] | "  hold: " + .),
        ( $v | wnodes($w)[]
          | if .kind == "worker" then worker_line($cfg; $v.x.blocked)
            elif .kind == "gate" then
              "  gate        \(.id)  \(.x.state)  \"\(.title // "")\""
              + (if .x.state == "open" then "  (record the founder's answer with: bm gate)" else "" end)
            else
              "  \(.kind)  \(.id)  \(.x.state)"
              + (if .x.state == "pending" then "  (done in the session; record with: bm done, or answer its gate)" else "" end)
            end ) );
