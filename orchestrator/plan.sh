#!/usr/bin/env bash
#
# bm plan: show the execution plan without running anything.
#
#   --graph <graph.json>   plan a recorded flow graph (see runner/flow.sh)
#   --config <brand.yaml>  plan the seven brand waves (same as launch --dry-run)
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

for arg in "$@"; do
    if [[ "$arg" == "--graph" ]]; then
        exec "${BASH:-bash}" "$PROJECT_ROOT/runner/flow.sh" plan "$@"
    fi
done

exec "${BASH:-bash}" "$PROJECT_ROOT/runner/launch.sh" "$@" --dry-run
