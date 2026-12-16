#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

if [[ "${STATUS_TRIO_ALLOW_VISIBLE_UI_TESTS:-0}" == "1" ]]; then
    echo "Visible AppKit UI tests enabled: this run may display windows and menu-bar items."
else
    echo "Visible AppKit UI tests are skipped; non-UI tests retain their normal assertions."
    echo "Live UI coverage requires a separately authorized session (STATUS_TRIO_ALLOW_VISIBLE_UI_TESTS=1)."
fi

# Enforce the AGENTS.md rule the CI toolchain needs: never pass an
# actor-isolated method as a function value (docs/swift-ci-compatibility.md).
# Unconditional, so a filtered run still enforces the rule even though
# ForbiddenPatternGuardTests is filtered out.
bash "$SCRIPT_DIR/check-forbidden-patterns.sh"

# Enforce the mechanically checkable agent-context rules: weak let,
# isolated deinit, skill identity, and rule reference integrity. Unconditional
# for the same reason as the forbidden-pattern guard: a filtered run must not
# be able to skip them.
bash "$SCRIPT_DIR/check-agent-context.sh"

# Opt-in process-level parallelism for XCTest. Swift Testing is already
# parallel. The default stays serial so delivery evidence is unchanged; set
# STATUS_TRIO_TEST_PARALLEL=1 for a faster local run once the tree is warm.
PARALLEL_ARGS=()
if [[ "${STATUS_TRIO_TEST_PARALLEL:-0}" == "1" ]]; then
    PARALLEL_ARGS+=(--parallel)
fi

if [[ $# -gt 0 ]]; then
    FILTER_LOG="$(mktemp "${TMPDIR:-/tmp}/StatusTrioFilteredTest.XXXXXX")"
    trap 'rm -f "$FILTER_LOG"' EXIT
    set +e
    swift test ${PARALLEL_ARGS[@]+"${PARALLEL_ARGS[@]}"} --filter "$1" 2>&1 | tee "$FILTER_LOG"
    TEST_STATUS="${PIPESTATUS[0]}"
    set -e
    if [[ "$TEST_STATUS" -ne 0 ]]; then
        exit "$TEST_STATUS"
    fi
    if grep -Fq "No matching test cases were run" "$FILTER_LOG"; then
        echo "Error: Swift test filter matched no test cases: $1" >&2
        exit 1
    fi
else
    swift test ${PARALLEL_ARGS[@]+"${PARALLEL_ARGS[@]}"}
fi
