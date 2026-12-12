#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/StatusTrioVerifyLocal.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "verify-local contract failed: $*" >&2
    exit 1
}

expect_failure() {
    local label="$1"
    shift
    if "$@" >"$WORK/output.log" 2>&1; then
        fail "$label was accepted"
    fi
}

make_fixture() {
    local fixture="$1"
    mkdir -p "$fixture/scripts"
    cp "$ROOT/scripts/verify-local.sh" "$fixture/scripts/verify-local.sh"
    cp "$ROOT/scripts/test.sh" "$fixture/scripts/test.sh"
    chmod +x "$fixture/scripts/verify-local.sh" "$fixture/scripts/test.sh"

    cat > "$fixture/scripts/check-forbidden-patterns.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'forbidden\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/check-agent-context.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'agent-context\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-macos13-deployment-contract.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'deployment\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-macos13-deployment-contract-regressions.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'deployment-regressions\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-appcast-minimum-system-version.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'appcast\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-info-plist-version-sync.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'version-sync\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-privileged-helper-bundle-contract.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'helper-contract\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-mobile-battery-helper.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'mobile-helper\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-mobile-battery-rpaths.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'mobile-rpaths\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-otool-dependencies.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'otool\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-macos13-sparkle-contract.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'sparkle\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-mobile-battery-source-cache.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'mobile-source-cache\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-release-workflow-policy.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'release-policy\n' >> "${VERIFY_TRACE:?}"
SH
    for script in test-mobile-battery-build-cache.sh test-ci-diagnostics.sh \
        test-ci-workflow.sh test-build-timing.sh test-launch-computer-use.sh \
        test-background-ui-configuration.sh test-ui-focus-coverage.sh; do
        printf '#!/usr/bin/env bash\nexit 0\n' > "$fixture/scripts/$script"
    done
    cat > "$fixture/scripts/test-powerui-charge-restore.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'powerui-restore\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-release-pipeline.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'release-pipeline\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-release-notarization.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'release-notarization\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-dmg-installer.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'dmg-installer\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-mobile-battery-clang-version.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'clang\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-gitee-mirror.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'gitee-mirror\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-gitee-sync-workflow.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'gitee-workflow\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-verify-local.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'self-test\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-workflow-policy.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'workflow-policy\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-macos13-bundle-contract.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'bundle\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-app-icon-contract.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'app-icon-contract\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/test-verify-local-bundle.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'bundle-self-test\n' >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/build-app.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'build-app %s BUNDLE_ID=%s APP_NAME=%s UNIVERSAL_BUILD=%s\n' \
    "$*" "${BUNDLE_ID:-}" "${APP_NAME:-}" "${UNIVERSAL_BUILD:-}" >> "${VERIFY_TRACE:?}"
if [[ "${BUILD_APP_STATUS:-0}" != "0" ]]; then
    printf 'error: deterministic app bundle failure\n' >&2
    exit "$BUILD_APP_STATUS"
fi
SH
    cat > "$fixture/scripts/verify-platform-version.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'platform %s\n' "$*" >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/verify-mobile-battery-bundle.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'mobile-bundle %s\n' "$*" >> "${VERIFY_TRACE:?}"
SH
    cat > "$fixture/scripts/verify-privileged-helper-bundle.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'helper-bundle %s\n' "$*" >> "${VERIFY_TRACE:?}"
SH

    cat > "$fixture/swift" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'swift %s\n' "$*" >> "${VERIFY_TRACE:?}"
NORMALIZED=()
for arg in "$@"; do
    [[ "$arg" == "--parallel" ]] || NORMALIZED+=("$arg")
done
NORMALIZED_COMMAND="${NORMALIZED[*]}"
if [[ "$1" == "test" ]]; then
    if [[ "$NORMALIZED_COMMAND" == "test --filter NoMatchGuardTests" ]]; then
        printf 'warning: No matching test cases were run\n' >&2
        exit 0
    fi
    if [[ -n "${SWIFT_TEST_STDERR:-}" ]]; then
        printf '%s\n' "$SWIFT_TEST_STDERR" >&2
    fi
    exit "${SWIFT_TEST_STATUS:-0}"
fi
if [[ "$1" == "build" ]]; then
    exit "${SWIFT_BUILD_STATUS:-0}"
fi
if [[ "$1" == "--version" ]]; then
    printf 'Swift fixture\n'
    exit 0
fi
exit 2
SH
    chmod +x "$fixture/swift"

    cat > "$fixture/xcodebuild" <<'SH'
#!/usr/bin/env bash
printf 'Xcode fixture\n'
SH
    cat > "$fixture/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$*" == "rev-parse --verify HEAD" ]]; then
    printf '0123456789abcdef0123456789abcdef01234567\n'
    exit 0
fi
if [[ "$*" == "status --porcelain=v1 --untracked-files=all" ]]; then
    printf '%s' "${GIT_STATUS:-}"
    exit 0
fi
if [[ "$*" == "branch --show-current" ]]; then
    printf 'codex/fixture\n'
    exit 0
fi
exec /usr/bin/git "$@"
SH
    cat > "$fixture/xcrun" <<'SH'
#!/usr/bin/env bash
printf '27.0\n'
SH
    chmod +x "$fixture/xcodebuild" "$fixture/git" "$fixture/xcrun" \
        "$fixture/scripts/build-app.sh" \
        "$fixture/scripts/verify-platform-version.sh" \
        "$fixture/scripts/verify-mobile-battery-bundle.sh" \
        "$fixture/scripts/verify-privileged-helper-bundle.sh" \
        "$fixture/scripts/test-app-icon-contract.sh" \
        "$fixture/scripts/test-verify-local-bundle.sh"
}

make_fixture "$WORK/repo"
export PATH="$WORK/repo:$PATH"
export VERIFY_TRACE="$WORK/trace"

expect_failure "missing verification mode" bash "$WORK/repo/scripts/verify-local.sh"
expect_failure "unknown verification mode" bash "$WORK/repo/scripts/verify-local.sh" "strict"
expect_failure "unknown two-word verification mode" bash "$WORK/repo/scripts/verify-local.sh" "quick check"
if [[ -e "$VERIFY_TRACE" ]]; then
    fail "argument validation ran a verification step"
fi

bash "$WORK/repo/scripts/verify-local.sh" quick >"$WORK/quick.log" 2>&1 ||
    fail "quick verification failed"
for expected in forbidden "--filter"; do
    grep -Fq -- "$expected" "$VERIFY_TRACE" ||
        fail "quick verification did not run $expected"
done
grep -Fq "0123456789abcdef0123456789abcdef01234567" "$WORK/quick.log" ||
    fail "quick verification did not report HEAD"
grep -Fq "Xcode fixture" "$WORK/quick.log" ||
    fail "quick verification did not report Xcode"
grep -Fq "quick" "$WORK/quick.log" ||
    fail "quick verification did not report its scope"

: > "$VERIFY_TRACE"
STATUS_TRIO_TEST_PARALLEL=1 \
    bash "$WORK/repo/scripts/verify-local.sh" quick >"$WORK/quick-parallel.log" 2>&1 ||
    fail "parallel quick verification failed"
grep -Fq "swift test --parallel --filter" "$VERIFY_TRACE" ||
    fail "parallel quick verification did not forward --parallel"
if grep -Fq "deployment" "$VERIFY_TRACE"; then
    fail "quick verification ran full compatibility checks"
fi
if [[ -s "$WORK/repo/.build/local-verification/status.txt" ]]; then
    fail "successful quick verification wrote a failure record"
fi

: > "$VERIFY_TRACE"
bash "$WORK/repo/scripts/verify-local.sh" quick BatteryMonitorTests >"$WORK/filtered.log" 2>&1 ||
    fail "filtered quick verification failed"
grep -Fq -- "--filter BatteryMonitorTests" "$VERIFY_TRACE" ||
    fail "quick verification did not pass a focused filter to test.sh"

: > "$VERIFY_TRACE"
expect_failure "a focused filter that matches no tests" \
    bash "$WORK/repo/scripts/verify-local.sh" quick NoMatchGuardTests
grep -Fq "step=Forbidden patterns + focused tests" \
    "$WORK/repo/.build/local-verification/status.txt" ||
    fail "zero-match verification did not record the focused-test step"
grep -Fq "Swift test filter matched no test cases" \
    "$WORK/repo/.build/local-verification/log.txt" ||
    fail "zero-match verification did not fail with the filter guard message"

: > "$VERIFY_TRACE"
SWIFT_TEST_STDERR="error: deterministic fixture failure" SWIFT_TEST_STATUS=7 \
    expect_failure "a failing quick verification" \
    bash "$WORK/repo/scripts/verify-local.sh" quick BatteryMonitorTests
grep -Fq "quick" "$WORK/repo/.build/local-verification/status.txt" ||
    fail "failed quick verification did not record its mode"
grep -Fq "Forbidden patterns" "$WORK/repo/.build/local-verification/status.txt" ||
    fail "failed quick verification did not record the failed step"
grep -Fq "error: deterministic fixture failure" "$WORK/repo/.build/local-verification/log.txt" ||
    fail "failed quick verification did not preserve the failure log"

: > "$VERIFY_TRACE"
GIT_STATUS=" M Sources/StatusTrio/StatusTrioApp.swift" \
    bash "$WORK/repo/scripts/verify-local.sh" quick >"$WORK/dirty.log" 2>&1 ||
    fail "quick verification rejected an uncommitted allowed file"
grep -Fq "uncommitted: 1 change" "$WORK/dirty.log" ||
    fail "quick verification did not report its uncommitted change"

: > "$VERIFY_TRACE"
GIT_STATUS=$'?? Tests/StatusTrioCoreTests/NewRegressionTests.swift\n' \
    bash "$WORK/repo/scripts/verify-local.sh" quick >"$WORK/untracked.log" 2>&1 ||
    fail "quick verification rejected an untracked source or test file"
grep -Fq "uncommitted: 1 change" "$WORK/untracked.log" ||
    fail "quick verification did not report an untracked change"
if grep -Fq "untracked files ignored" "$WORK/untracked.log"; then
    fail "quick verification claimed untracked files were ignored"
fi

: > "$VERIFY_TRACE"
bash "$WORK/repo/scripts/verify-local.sh" docs >"$WORK/docs.log" 2>&1 ||
    fail "documentation/localization verification failed"
for expected in forbidden "--filter LocalizationTests" \
    "--filter LocalizationParityTests" \
    "--filter ChargingEffectLocalizationTests" \
    "--filter MenuBarHelpLocalizationTests" \
    "workflow-policy"; do
    grep -Fq -- "$expected" "$VERIFY_TRACE" ||
        fail "docs verification did not run $expected"
done
if grep -Fq "BatteryMonitorTests" "$VERIFY_TRACE" ||
    grep -Fq "deployment" "$VERIFY_TRACE" ||
    grep -Fq "build-app" "$VERIFY_TRACE"; then
    fail "docs verification ran a quick or full test/build scope"
fi
grep -Fq "mode: docs" "$WORK/docs.log" ||
    fail "docs verification did not report its mode"

: > "$VERIFY_TRACE"
bash "$WORK/repo/scripts/verify-local.sh" full >"$WORK/full.log" 2>&1 ||
    fail "full verification failed"
for expected in forbidden "swift test" "swift build -c release" powerui-restore deployment deployment-regressions \
    appcast version-sync helper-contract mobile-helper mobile-rpaths otool sparkle mobile-source-cache clang \
    gitee-mirror gitee-workflow self-test workflow-policy bundle-self-test bundle app-icon-contract \
    "build-app release no-open" \
    "BUNDLE_ID=com.lingsmbp.StatusTrio.dev.verify-local" \
    "APP_NAME=Status Trio (Verify Local)" "UNIVERSAL_BUILD=0" \
    "platform dist/StatusTrio.app/Contents/MacOS/StatusTrio 13.0 26" \
    "mobile-bundle dist/StatusTrio.app" "helper-bundle dist/StatusTrio.app"; do
    grep -Fq -- "$expected" "$VERIFY_TRACE" ||
        fail "full verification did not run $expected"
done
if [[ -s "$WORK/repo/.build/local-verification/status.txt" ]]; then
    fail "successful full verification wrote a failure record"
fi
grep -Fq "full" "$WORK/full.log" ||
    fail "full verification did not report its scope"
grep -Fq "non-Universal" "$WORK/full.log" ||
    fail "full verification did not disclose its non-Universal bundle boundary"
if grep -Fq "release-pipeline" "$VERIFY_TRACE" ||
    grep -Fq "release-policy" "$VERIFY_TRACE" ||
    grep -Fq "release-notarization" "$VERIFY_TRACE" ||
    grep -Fq "dmg-installer" "$VERIFY_TRACE"; then
    fail "full verification ran offline release simulations"
fi

: > "$VERIFY_TRACE"
bash "$WORK/repo/scripts/verify-local.sh" release >"$WORK/release.log" 2>&1 ||
    fail "release verification failed"
for expected in forbidden "swift test" "swift build -c release" release-policy release-pipeline \
    release-notarization dmg-installer "platform dist/StatusTrio.app/Contents/MacOS/StatusTrio 13.0 26"; do
    grep -Fq -- "$expected" "$VERIFY_TRACE" ||
        fail "release verification did not run $expected"
done
grep -Fq "mode: release" "$WORK/release.log" ||
    fail "release verification did not report its mode"
grep -Fq "Release mode additionally" "$WORK/release.log" ||
    fail "release verification did not disclose its release simulations"

rm -rf "$WORK/repo/.build/local-verification"
: > "$VERIFY_TRACE"
BUILD_APP_STATUS=11 expect_failure "a failing full app bundle build" \
    bash "$WORK/repo/scripts/verify-local.sh" full
grep -Fq "App bundle build" "$WORK/repo/.build/local-verification/status.txt" ||
    fail "failed full verification did not record the app bundle step"
grep -Fq "error: deterministic app bundle failure" "$WORK/repo/.build/local-verification/log.txt" ||
    fail "failed app bundle build did not preserve its failure log"
if grep -Fq "mobile-bundle" "$VERIFY_TRACE"; then
    fail "full verification continued into bundle checks after the app build failed"
fi

rm -rf "$WORK/repo/.build/local-verification"
: > "$VERIFY_TRACE"
SWIFT_BUILD_STATUS=9 expect_failure "a failing full build" \
    bash "$WORK/repo/scripts/verify-local.sh" full
grep -Fq "Release build" "$WORK/repo/.build/local-verification/status.txt" ||
    fail "failed full verification did not record the Release build step"

# Bash parses only its first script argument; a later broken script must fail too.
printf 'if then\n' > "$WORK/repo/scripts/zzzz-invalid-syntax.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/repo/scripts/zzzzz-valid-syntax.sh"
: > "$VERIFY_TRACE"
expect_failure "a syntax error after the first script" \
    bash "$WORK/repo/scripts/verify-local.sh" quick
grep -Fq "step=Shell syntax" "$WORK/repo/.build/local-verification/status.txt" ||
    fail "syntax failure did not record the syntax step"
if grep -Fq "swift test" "$VERIFY_TRACE"; then
    fail "Swift tests ran after a shell syntax failure"
fi

echo "verify-local contract passed"
