#!/usr/bin/env bash
#
# Meristem flow mode entry point. See lib/flow.sh for what each command does.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/flow.sh
source "$SCRIPT_DIR/lib/flow.sh"

main() {
    [[ $# -ge 1 ]] || { flow_usage; exit 1; }
    local cmd="$1"
    shift
    case "$cmd" in
        plan|resume|launch|gate|done|supersede) ;;
        -h|--help|help) flow_usage; exit 0 ;;
        *) die "Unknown flow command: $cmd" ;;
    esac

    flow_parse_args "$@"

    local status=0
    "flow_cmd_$cmd" || status=$?
    exit "$status"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
