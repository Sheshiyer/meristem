#!/usr/bin/env bash
#
# brandmint v2 - Agent-Native Brand Pipeline
# Main entry point
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

VERSION="2.0.0-alpha"

usage() {
    cat <<EOF
brandmint v2 - Agent-Native Brand Pipeline

Usage: bm <command> [options]

Commands:
    launch      Run pipeline (all waves or subset)
    status      Check pipeline state
    resume      Resume from last checkpoint
    plan        Show the execution plan without running anything
    gate        Flow mode: record the founder's answer at a gate
    done        Flow mode: record an in-session node as done
    supersede   Flow mode: mark a node's outputs as superseded
    checkpoint  Run health check between waves
    improve     Extract learnings from last run

Options:
    --config <path>         Brand config YAML (required)
    --waves <range>         Wave range (e.g., 1-3, default: 1-7)
    --non-interactive       No prompts, fail on missing data
    --dry-run               Show plan without executing
    --verbose               Enable debug output
    --graph <path>          Run a recorded flow graph instead of the seven
                            brand waves (plan, resume, launch, gate, done,
                            supersede). The graph supplies the wave list, so
                            any wave count and sub-waves such as 2a, 2b work.
                            Details: bm launch --graph <path> --help

Wave Reference:
    1: Foundation   (brand-foundation, buyer-persona, competitor-analysis)
    2: Strategy     (voice-tone, positioning, messaging, brand-story)
    3: Identity     (logo, colors, typography, visual-language)
    4: Photography  (lifestyle, product, hero shots)
    5: Illustration (brand-illustrations, icons, patterns)
    6: Content      (landing-page, emails, ads, press-release)
    7: Synthesis    (notebooklm, brand-docs, wiki)

Examples:
    bm launch --config /path/to/brand-config.yaml --waves 1-3
    bm status --config /path/to/brand-config.yaml
    bm resume --config /path/to/brand-config.yaml
    bm plan --config /path/to/brand-config.yaml --waves 1-7 --dry-run

Environment:
    BRANDMINT_VAULT     Override vault location (default: ./orchestrator/vault)
    BRANDMINT_VERBOSE   Enable verbose output (set to 1)

Version: $VERSION
EOF
}

# A command whose script is missing must say so, not exit 127.
run_script() {
    local script="$1"
    shift
    [[ -f "$script" ]] || die "This checkout has no ${script#"$PROJECT_ROOT"/}; the command is not available"
    exec "${BASH:-bash}" "$script" "$@"
}

has_graph() {
    local arg
    for arg in "$@"; do
        [[ "$arg" == "--graph" ]] && return 0
    done
    return 1
}

main() {
    [[ $# -lt 1 ]] && { usage; exit 1; }
    
    local cmd="$1"
    shift
    
    case "$cmd" in
        launch)
            if has_graph "$@"; then
                run_script "$SCRIPT_DIR/flow.sh" launch "$@"
            fi
            run_script "$SCRIPT_DIR/launch.sh" "$@"
            ;;
        status)
            run_script "$SCRIPT_DIR/status.sh" "$@"
            ;;
        resume)
            run_script "$SCRIPT_DIR/resume.sh" "$@"
            ;;
        plan)
            run_script "$PROJECT_ROOT/orchestrator/plan.sh" "$@"
            ;;
        gate|done|supersede)
            run_script "$SCRIPT_DIR/flow.sh" "$cmd" "$@"
            ;;
        checkpoint)
            run_script "$PROJECT_ROOT/orchestrator/checkpoint.sh" "$@"
            ;;
        improve)
            run_script "$PROJECT_ROOT/orchestrator/improve.sh" "$@"
            ;;
        version|--version|-v)
            echo "brandmint v$VERSION"
            exit 0
            ;;
        -h|--help|help)
            usage
            exit 0
            ;;
        *)
            log_error "Unknown command: $cmd"
            echo "Run 'bm --help' for usage."
            exit 1
            ;;
    esac
}

main "$@"
