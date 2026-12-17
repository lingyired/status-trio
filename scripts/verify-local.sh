#!/usr/bin/env bash
# Risk-sized local verification for agent work. This intentionally stops short
# of release packaging, signing, notarization, and publication.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MODE="${1:-}"
if [[ "$MODE" != "quick" && "$MODE" != "docs" && "$MODE" != "full" && "$MODE" != "release" ]]; then
    echo "Usage: $0 <quick|docs|full|release> [swift-test-filter]" >&2
    exit 2
fi

FILTER="${2:-ForbiddenPatternGuardTests|Issue30WiFiAlignmentTests|IconSurfaceIntegrationTests}"
LOG_DIR="$ROOT/.build/local-verification"
LOG_FILE="$LOG_DIR/log.txt"
STATUS_FILE="$LOG_DIR/status.txt"
mkdir -p "$LOG_DIR"
: > "$LOG_FILE"
: > "$STATUS_FILE"

step_failed() {
    local step="$1"
    local status="$2"
    {
        printf 'mode=%s\n' "$MODE"
        printf 'step=%s\n' "$step"
        printf 'exit=%s\n' "$status"
    } > "$STATUS_FILE"
    echo "Local verification failed: mode=$MODE step=$step exit=$status" >&2
    echo "Log: $LOG_FILE" >&2
    exit "$status"
}

run_step() {
    local label="$1"
    shift
    local status log_file
    log_file="$(mktemp "${TMPDIR:-/tmp}/StatusTrioVerifyStep.XXXXXX")"
    printf '\n== %s ==\n' "$label" | tee -a "$LOG_FILE"
    printf '  $' | tee -a "$LOG_FILE"
    printf ' %q' "$@" | tee -a "$LOG_FILE"
    printf '\n' | tee -a "$LOG_FILE"

    set +e
    "$@" >"$log_file" 2>&1
    status=$?
    set -e
    cat "$log_file" >> "$LOG_FILE"
    cat "$log_file"
    rm -f "$log_file"

    if [[ "$status" -ne 0 ]]; then
        step_failed "$label" "$status"
    fi
}

# Run independent checks concurrently, then print their captured output in the
# declared order so the verification log stays readable and deterministic.
run_parallel_steps() {
    local label="$1"
    shift
    local -a checks=("$@")
    local -a pids=()
    local -a statuses=()
    local work i failed_label="" failed_status=0
    work="$(mktemp -d "${TMPDIR:-/tmp}/StatusTrioParallel.XXXXXX")"

    printf '\n== %s (%d checks in parallel) ==\n' "$label" "${#checks[@]}" | tee -a "$LOG_FILE"
    for ((i = 0; i < ${#checks[@]}; i++)); do
        printf '  - %s\n' "$(basename "${checks[$i]}")" | tee -a "$LOG_FILE"
        ( bash "${checks[$i]}" >"$work/$i.log" 2>&1 ) &
        pids[$i]=$!
    done

    for ((i = 0; i < ${#checks[@]}; i++)); do
        if wait "${pids[$i]}"; then
            statuses[$i]=0
        else
            statuses[$i]=$?
        fi
    done

    for ((i = 0; i < ${#checks[@]}; i++)); do
        printf '\n== %s: %s ==\n' "$label" "$(basename "${checks[$i]}")" | tee -a "$LOG_FILE"
        printf '  $ bash %s\n' "${checks[$i]}" | tee -a "$LOG_FILE"
        cat "$work/$i.log" >> "$LOG_FILE"
        cat "$work/$i.log"
        if [[ "${statuses[$i]}" -ne 0 && -z "$failed_label" ]]; then
            failed_label="$(basename "${checks[$i]}")"
            failed_status="${statuses[$i]}"
        fi
    done

    rm -rf "$work"
    if [[ -n "$failed_label" ]]; then
        step_failed "Native check: $failed_label" "$failed_status"
    fi
}

HEAD="$(git rev-parse --verify HEAD)"
BRANCH="$(git branch --show-current 2>/dev/null || true)"
[[ -n "$BRANCH" ]] || BRANCH="detached"
WORKING_STATUS="$(git status --porcelain=v1 --untracked-files=all)"
WORKING_CHANGES="$(printf '%s\n' "$WORKING_STATUS" | awk 'NF { count++ } END { print count + 0 }')"

echo "Local verification"
echo "mode: $MODE"
echo "head: $HEAD"
echo "branch: $BRANCH"
if [[ "$WORKING_CHANGES" -eq 0 ]]; then
    echo "working tree: clean"
else
    echo "uncommitted: $WORKING_CHANGES change$([[ "$WORKING_CHANGES" -eq 1 ]] || echo s)"
fi
echo "scope: $MODE"
echo "not verified: UI/runtime behavior, hardware, signing, notarization, DMG, release, appcast"
echo "toolchain:"

run_step "Xcode version" xcodebuild -version
run_step "Swift version" swift --version
run_step "macOS SDK version" xcrun --sdk macosx --show-sdk-version

shopt -s nullglob
SYNTAX_FILES=("scripts/"*.sh)
run_step "Shell syntax" bash -e -c 'for script; do bash -n "$script"; done' \
    bash "${SYNTAX_FILES[@]}"

if [[ "$MODE" == "quick" ]]; then
    echo "quick filter: $FILTER"
    run_step "Forbidden patterns + focused tests" bash scripts/test.sh "$FILTER"
elif [[ "$MODE" == "docs" ]]; then
    DOC_TEST_FILTERS=(
        LocalizationTests
        LocalizationParityTests
        ChargingEffectLocalizationTests
        MenuBarHelpLocalizationTests
    )
    for filter in "${DOC_TEST_FILTERS[@]}"; do
        run_step "Documentation: $filter" bash scripts/test.sh "$filter"
    done
    run_step "Documentation policy" bash scripts/test-workflow-policy.sh
else
    run_step "Swift tests + forbidden patterns" bash scripts/test.sh
    run_step "Release build" swift build -c release
    APP_PATH="dist/StatusTrio.app"
    # A worktree build may be serving the user's real menu bar throughout
    # verification. Keep that bundle in place until an explicit rebuild.
    if [[ -f "$APP_PATH/Contents/Info.plist" ]] &&
        plutil -extract STDevelopmentCodename raw "$APP_PATH/Contents/Info.plist" >/dev/null 2>&1; then
        APP_PATH=".build/local-verification/StatusTrio.app"
    fi
    APP_DIR="$ROOT/$APP_PATH"
    if [[ -n "$(find "$APP_DIR" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]]; then
        echo "Removing stale local app bundle before verification: $APP_DIR"
        rm -rf "$APP_DIR"
    fi
    run_step "App bundle build" env \
        APP_OUTPUT_PATH="$APP_DIR" \
        BUNDLE_ID=com.lingsmbp.StatusTrio.dev.verify-local \
        APP_NAME="Status Trio (Verify Local)" \
        UNIVERSAL_BUILD=0 \
        bash scripts/build-app.sh release no-open
    run_step "Platform and SDK contract" bash scripts/verify-platform-version.sh \
        "$APP_PATH/Contents/MacOS/StatusTrio" 13.0 26
    run_step "Gitee mirror scripts (offline)" bash scripts/test-gitee-mirror.sh
    run_step "Mobile battery bundle" bash scripts/verify-mobile-battery-bundle.sh "$APP_PATH"
    run_step "Privileged helper bundle" bash scripts/verify-privileged-helper-bundle.sh "$APP_PATH"
    if [[ -f "$ROOT/scripts/check-info-plist-version-sync.sh" ]]; then
        run_step "Info.plist version sync" bash scripts/check-info-plist-version-sync.sh
    fi

    # Bundle-dependent checks keep the serial order: they read the app bundle,
    # the mobile-battery build tree and the generated plists.
    BUNDLE_CHECKS=(
        "scripts/test-macos13-bundle-contract.sh"
        "scripts/test-app-icon-contract.sh"
        "scripts/test-privileged-helper-bundle-contract.sh"
        "scripts/test-mobile-battery-helper.sh"
        "scripts/test-mobile-battery-rpaths.sh"
        "scripts/test-otool-dependencies.sh"
        "scripts/test-macos13-sparkle-contract.sh"
        "scripts/test-mobile-battery-source-cache.sh"
        "scripts/test-mobile-battery-build-cache.sh"
    )
    for check in "${BUNDLE_CHECKS[@]}"; do
        run_step "Native check: $(basename "$check")" bash "$check"
    done

    # Repository-only checks use temp directories and touch no shared artifact,
    # so they run concurrently.
    PARALLEL_CHECKS=(
        "scripts/test-powerui-charge-restore.sh"
        "scripts/test-macos13-deployment-contract-regressions.sh"
        "scripts/test-macos13-deployment-contract.sh"
        "scripts/test-appcast-minimum-system-version.sh"
        "scripts/test-info-plist-version-sync.sh"
        "scripts/test-ci-diagnostics.sh"
        "scripts/test-ci-workflow.sh"
        "scripts/test-gitee-sync-workflow.sh"
        "scripts/test-build-timing.sh"
        "scripts/test-launch-computer-use.sh"
        "scripts/test-background-ui-configuration.sh"
        "scripts/test-ui-focus-coverage.sh"
        "scripts/test-mobile-battery-clang-version.sh"
        "scripts/test-verify-local.sh"
        "scripts/test-verify-local-bundle.sh"
        "scripts/test-workflow-policy.sh"
    )
    run_parallel_steps "Native check" "${PARALLEL_CHECKS[@]}"

    if [[ "$MODE" == "release" ]]; then
        RELEASE_SIMULATION_CHECKS=(
            "scripts/test-release-workflow-policy.sh"
            "scripts/test-release-pipeline.sh"
            "scripts/test-release-notarization.sh"
            "scripts/test-dmg-installer.sh"
        )
        run_parallel_steps "Release simulation" "${RELEASE_SIMULATION_CHECKS[@]}"
    fi
fi

echo
echo "Local verification passed: mode=$MODE head=$HEAD"
if [[ "$MODE" == "quick" ]]; then
    echo "This is focused local evidence, not a full suite, runtime check, or release approval."
elif [[ "$MODE" == "docs" ]]; then
    echo "This is documentation/localization evidence, not a full suite or runtime check."
else
    echo "Full local checks include a non-Universal ad hoc app bundle and bundle contracts."
    if [[ "$MODE" == "release" ]]; then
        echo "Release mode additionally runs the offline release-pipeline simulations."
    else
        echo "Offline release-pipeline simulations are not part of full; run mode release for them."
    fi
    echo "They do not replace signing, notarization, DMG, formal release CI, Universal packaging,"
    echo "or macOS 13/macOS 26+ runtime acceptance."
fi
