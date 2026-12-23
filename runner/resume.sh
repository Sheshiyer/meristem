#!/usr/bin/env bash
#
# bm resume: continue from the first wave that is not complete.
#
#   --graph <graph.json>   resume a recorded flow graph (see runner/flow.sh)
#   --config <brand.yaml>  resume the brand waves from .brandmint/state.json
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

for arg in "$@"; do
    if [[ "$arg" == "--graph" ]]; then
        exec "${BASH:-bash}" "$SCRIPT_DIR/flow.sh" resume "$@"
    fi
done

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

CONFIG=""
PASS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --config) CONFIG="$2"; shift 2 ;;
        --dry-run|--non-interactive) PASS+=("$1"); shift ;;
        -h|--help) echo "Usage: bm resume --config <path> [--dry-run] [--non-interactive]"; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done
[[ -n "$CONFIG" ]] || die "Missing required option: --config"
require_file "$CONFIG" "brand config"

brand_dir="$(dirname "$(realpath "$CONFIG")")"
state="$(state_file "$brand_dir")"
last="${#WAVE_CLUSTERS[@]}"
next=1

if [[ -f "$state" ]]; then
    next=""
    for ((wave = 1; wave <= last; wave++)); do
        if ! jq -e --argjson w "$wave" '(.completed_waves // []) | index($w) != null' "$state" >/dev/null 2>&1; then
            next="$wave"
            break
        fi
    done
    if [[ -z "$next" ]]; then
        log_success "Nothing to resume: all $last waves are complete"
        exit 0
    fi
fi

log_info "Resuming from wave $next of $last"
exec "${BASH:-bash}" "$SCRIPT_DIR/launch.sh" --config "$CONFIG" --waves "$next-$last" ${PASS[@]+"${PASS[@]}"}
