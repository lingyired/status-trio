#!/usr/bin/env bash
# Builds the DEVELOPMENT app, then signs-notarizes-staples it so it opens on any
# Mac without a Gatekeeper prompt. This is the notarized dev build used for
# non-formal distribution (per the user's 2026-11-27 rule: non-formal builds,
# including dev builds, ship as notarized packages).
#
# The plain, non-notarized dev build (build-dev-app.sh / build-worktree.sh) is
# intentionally kept unchanged so machines without a notarization profile can
# still build and run a dev app. This script is an opt-in extra entry point.
#
# Usage: build-dev-app-notarized.sh [configuration] [open|no-open]
#   configuration defaults to "release", the trailing action defaults to "open".
#
# Environment:
#   NOTARY_PROFILE  notarytool keychain profile (default: status-trio-notary)
#   NOTARY_KEYCHAIN optional keychain path passed to notarytool
#   plus all DEV_* / CODE_SIGN_IDENTITY overrides honored by build-dev-app.sh.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
NOTARY_PROFILE="${NOTARY_PROFILE:-status-trio-notary}"
CONFIGURATION="${1:-release}"
ACTION="${2:-open}"
DEV_APP_PATH="$ROOT/dist-dev/Status Trio Dev.app"

die() { echo "Notarized dev build error: $*" >&2; exit 1; }

for command in ditto xcrun codesign ruby; do
    command -v "$command" >/dev/null 2>&1 || die "required command '$command' is not available."
done

echo "==> Building development app ($CONFIGURATION)..."
# Run in a child process so build-dev-app.sh's trailing `exec` only replaces the
# child. no-open: we open it ourselves only after it is stapled.
bash "$ROOT/scripts/build-dev-app.sh" "$CONFIGURATION" no-open

[[ -d "$DEV_APP_PATH" ]] || die "dev app not found at $DEV_APP_PATH"

# Notarization only accepts a Developer ID signature (not ad-hoc).
SIGN_INFO="$(codesign -dvvv "$DEV_APP_PATH" 2>&1 || true)"
if ! grep -q "Authority=Developer ID Application" <<<"$SIGN_INFO"; then
    printf '%s\n' "$SIGN_INFO" >&2
    die "dev app is not Developer ID signed, so it cannot be notarized (use build-dev-app.sh for an ad-hoc dev build)."
fi

TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/StatusTrioDevNotary.XXXXXX")"
trap 'rm -rf "$TEMP_ROOT"' EXIT
ARCHIVE="$TEMP_ROOT/StatusTrioDev.zip"

echo "==> Packaging dev app for notarization..."
ditto -c -k --keepParent "$DEV_APP_PATH" "$ARCHIVE"

echo "==> Submitting to Apple notary service (profile: $NOTARY_PROFILE)..."
NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
if [[ -n "${NOTARY_KEYCHAIN:-}" ]]; then
    NOTARY_ARGS+=(--keychain "$NOTARY_KEYCHAIN")
fi
xcrun notarytool submit "$ARCHIVE" "${NOTARY_ARGS[@]}" --wait --output-format json > "$TEMP_ROOT/notary.json"
ruby -rjson -e '
    result = JSON.parse(File.read(ARGV[0]))
    abort("Notarization status was #{result["status"]}.") unless result["status"] == "Accepted"
' "$TEMP_ROOT/notary.json"

echo "==> Stapling notarization ticket..."
xcrun stapler staple "$DEV_APP_PATH"
xcrun stapler validate "$DEV_APP_PATH"

echo "==> Notarized dev app ready: $DEV_APP_PATH"
if [[ "$ACTION" == "open" ]]; then
    # `open` alone only activates an already-running instance, which would keep
    # the pre-rebuild binary on screen. Quit it first with the same graceful
    # wait build-app.sh uses, then open the freshly stapled bundle.
    BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEV_APP_PATH/Contents/Info.plist")"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in {1..20}; do
        if [[ -z "$(lsappinfo find bundleID="$BUNDLE_ID" 2>/dev/null || true)" ]]; then
            break
        fi
        sleep 0.1
    done
    if [[ -n "$(lsappinfo find bundleID="$BUNDLE_ID" 2>/dev/null || true)" ]]; then
        die "$BUNDLE_ID is still running after the graceful quit wait; refusing to open the rebuilt bundle."
    fi
    open "$DEV_APP_PATH"
fi
