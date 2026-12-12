#!/usr/bin/env bash
# Enforces the agent-facing rules that a script can decide without judgement.
#
# The rules live in AGENTS.md and .agents/rules/. Each check below is the
# mechanical half of a rule whose prose would otherwise have to be trusted:
#
#   1. Source hygiene (AGENTS.md "Swift Toolchain Compatibility"):
#      no `weak let`, no `isolated deinit`, no experimental `IsolatedDeinit`.
#      `nonisolated deinit` is not a match: the token boundary requires a
#      non-identifier character before `isolated`.
#   2. Skill identity (AGENTS.md "Project Skills"): every
#      .agents/skills/<name>/ has a SKILL.md whose frontmatter `name` is
#      exactly <name>.
#   3. Reference integrity: every repository path written in backticks or as a
#      Markdown link in AGENTS.md and .agents/rules/*.md exists. A rule that
#      points at a deleted file is worse than no rule.
#   4. Rule reachability: every .agents/rules/*.md is mentioned by AGENTS.md,
#      so a rule file cannot become invisible after an AGENTS.md rewrite.
#
# Line comments are stripped before check 1 so that a comment explaining the
# prohibition does not trip it. Block comments are not stripped: the check is
# deliberately fail-closed, and the fix for a block-comment hit is to reword
# the comment.
#
# Usage: check-agent-context.sh [--root <dir>] [--self-test]
# Exit codes: 0 = clean, 1 = a check failed or a self-test assertion failed,
#             2 = the arguments are unusable.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="scan"

usage() {
    echo "Usage: $0 [--root <dir>] [--self-test]" >&2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --root)
            [[ $# -ge 2 ]] || { usage; exit 2; }
            ROOT="$(cd -- "$2" && pwd)"
            shift 2
            ;;
        --self-test)
            MODE="self-test"
            shift
            ;;
        *)
            usage
            exit 2
            ;;
    esac
done

FAILURES=0

fail() {
    echo "agent-context: $*" >&2
    FAILURES=$((FAILURES + 1))
}

# Check 1: source hygiene. Comments are stripped first.
check_source_hygiene() {
    local output line
    output="$(
        cd "$ROOT" && {
            find Sources Tests -type f -name '*.swift' -print0 2>/dev/null
            if [[ -f Package.swift ]]; then
                printf 'Package.swift\0'
            fi
        } | xargs -0 awk '
            { code = $0; sub(/\/\/.*/, "", code) }
            code ~ /(^|[^[:alnum:]_])weak[[:space:]]+let([^[:alnum:]_]|$)/ {
                printf "%s:%d: weak let is forbidden (use weak var; DeinitProbe for teardown observations)\n", FILENAME, FNR
            }
            code ~ /(^|[^[:alnum:]_])isolated[[:space:]]+deinit([^[:alnum:]_]|$)/ {
                printf "%s:%d: isolated deinit is forbidden\n", FILENAME, FNR
            }
            code ~ /IsolatedDeinit/ {
                printf "%s:%d: experimental IsolatedDeinit is forbidden\n", FILENAME, FNR
            }
        '
    )"
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        fail "$line"
    done <<<"$output"
}

# Check 2: skill directory name == frontmatter name.
check_skills() {
    local dir name declared
    shopt -s nullglob
    for dir in "$ROOT"/.agents/skills/*/; do
        dir="${dir%/}"
        name="$(basename "$dir")"
        if [[ ! -f "$dir/SKILL.md" ]]; then
            fail ".agents/skills/$name/SKILL.md is missing"
            continue
        fi
        declared="$(sed -n 's/^name:[[:space:]]*//p' "$dir/SKILL.md" | head -1 | tr -d '\r')"
        if [[ "$declared" != "$name" ]]; then
            fail ".agents/skills/$name/SKILL.md declares name '$declared' (directory is '$name')"
        fi
    done
    shopt -u nullglob
}

# Check 3: referenced repository paths exist.
check_references() {
    local file path
    local -a files=("$ROOT/AGENTS.md")
    shopt -s nullglob
    files+=("$ROOT"/.agents/rules/*.md)
    shopt -u nullglob

    for file in "${files[@]}"; do
        [[ -f "$file" ]] || continue
        while IFS= read -r path; do
            [[ -e "$ROOT/$path" ]] || fail "${file#"$ROOT"/}: referenced path does not exist: $path"
        done < <(
            {
                # Backticked repository paths.
                grep -oE '`[^`]+`' "$file" | tr -d '`' \
                    | grep -E '^(docs|scripts|Sources|Tests|Support|\.agents|\.github)/' \
                    | grep -vE '[*<>|$()[:space:]]' || true
                # Markdown links to local paths.
                grep -oE '\]\([^)]+\)' "$file" | sed -E 's/^\]\(//; s/\)$//' \
                    | grep -vE '^(https?:|mailto:|#)' || true
            } | sed -E 's/[.,;:]+$//' | sort -u
        )
    done
}

# Check 4: every rule file is reachable from AGENTS.md.
check_rule_reachability() {
    local rule name
    if [[ ! -f "$ROOT/AGENTS.md" ]]; then
        fail "AGENTS.md is missing"
        return
    fi
    shopt -s nullglob
    for rule in "$ROOT"/.agents/rules/*.md; do
        name="$(basename "$rule")"
        if ! grep -Fq "$name" "$ROOT/AGENTS.md"; then
            fail ".agents/rules/$name is not referenced from AGENTS.md"
        fi
    done
    shopt -u nullglob
}

run_checks() {
    check_source_hygiene
    check_skills
    check_references
    check_rule_reachability
}

# Self-test: one clean fixture and one failing fixture per check.
self_test() {
    local fixture
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/StatusTrioAgentContext.XXXXXX")"
    trap 'rm -rf "${WORK_DIR:-}"' EXIT

    make_fixture() {
        local dir="$1"
        mkdir -p "$dir/Sources" "$dir/Tests" "$dir/.agents/skills/alpha" \
            "$dir/.agents/rules" "$dir/docs" "$dir/scripts"
        printf '# Rules\n\nRead `.agents/rules/test.md` and `docs/guide.md`.\n' > "$dir/AGENTS.md"
        printf '# Test rule\n\nSee `scripts/ok.sh`.\n' > "$dir/.agents/rules/test.md"
        printf 'name: alpha\ndescription: fixture\n' > "$dir/.agents/skills/alpha/SKILL.md"
        printf '# Guide\n' > "$dir/docs/guide.md"
        printf '#!/usr/bin/env bash\n' > "$dir/scripts/ok.sh"
        printf 'final class Good { weak var probe: AnyObject? }\n' > "$dir/Sources/Good.swift"
        printf 'import Foundation\n' > "$dir/Tests/GoodTests.swift"
        printf '// swift-tools-version: 6.0\n' > "$dir/Package.swift"
    }

    run_on() {
        bash "$0" --root "$1" >"$WORK_DIR/output.log" 2>&1
    }

    fixture="$WORK_DIR/valid"
    make_fixture "$fixture"
    if ! run_on "$fixture"; then
        echo "self-test: clean fixture failed:" >&2
        cat "$WORK_DIR/output.log" >&2
        exit 1
    fi

    expect_failure() {
        local label="$1" dir="$2"
        if run_on "$dir"; then
            echo "self-test: $label was accepted" >&2
            exit 1
        fi
    }

    fixture="$WORK_DIR/weak-let"
    make_fixture "$fixture"
    printf 'final class Bad { weak let probe: AnyObject? }\n' > "$fixture/Sources/Bad.swift"
    expect_failure "weak let" "$fixture"

    fixture="$WORK_DIR/isolated-deinit"
    make_fixture "$fixture"
    printf 'final class Bad { isolated deinit {} }\n' > "$fixture/Sources/Bad.swift"
    expect_failure "isolated deinit" "$fixture"

    fixture="$WORK_DIR/isolated-feature"
    make_fixture "$fixture"
    printf '.enableExperimentalFeature("IsolatedDeinit")\n' > "$fixture/Package.swift"
    expect_failure "IsolatedDeinit feature" "$fixture"

    fixture="$WORK_DIR/skill-mismatch"
    make_fixture "$fixture"
    printf 'name: beta\ndescription: fixture\n' > "$fixture/.agents/skills/alpha/SKILL.md"
    expect_failure "skill name mismatch" "$fixture"

    fixture="$WORK_DIR/missing-reference"
    make_fixture "$fixture"
    rm "$fixture/docs/guide.md"
    expect_failure "missing referenced path" "$fixture"

    fixture="$WORK_DIR/unreachable-rule"
    make_fixture "$fixture"
    printf '# Orphan\n' > "$fixture/.agents/rules/orphan.md"
    expect_failure "unreferenced rule file" "$fixture"

    echo "agent-context self-test passed"
}

if [[ "$MODE" == "self-test" ]]; then
    self_test
    exit 0
fi

run_checks
if [[ "$FAILURES" -ne 0 ]]; then
    echo "agent-context: $FAILURES check(s) failed" >&2
    exit 1
fi
echo "Agent context checks passed"
