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
#      .agents/skills/<name>/ that Git knows about has a SKILL.md whose
#      frontmatter `name` is exactly <name>. A Git checkout is read from the
#      stage-0 index so ignored local caches and unstaged edits are skipped;
#      a plain `--root` tree without Git still uses a directory scan.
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
check_skill_name() {
    local name="$1" content="$2" declared
    declared="$(awk '/^name:/ {
        sub(/^name:[[:space:]]*/, "")
        sub(/\r$/, "")
        print
        exit
    }' <<<"$content")"
    if [[ "$declared" != "$name" ]]; then
        fail ".agents/skills/$name/SKILL.md declares name '$declared' (directory is '$name')"
    fi
}

check_skill_directory() {
    local name="$1"
    local skill_md="$ROOT/.agents/skills/$name/SKILL.md"
    if [[ ! -f "$skill_md" ]]; then
        fail ".agents/skills/$name/SKILL.md is missing"
        return
    fi
    check_skill_name "$name" "$(<"$skill_md")"
}

# In Git mode the index is authoritative: read the stage-0 blob so a staged
# mismatch is caught even when the worktree copy is correct, and an unstaged
# worktree edit cannot change the verdict.
check_skill_directory_in_index() {
    local name="$1" content
    if ! content="$(git -C "$ROOT" cat-file blob ":./.agents/skills/$name/SKILL.md" 2>/dev/null)"; then
        fail ".agents/skills/$name/SKILL.md is missing from the Git index"
        return
    fi
    check_skill_name "$name" "$content"
}

check_skills_by_scanning() {
    local dir name
    shopt -s nullglob
    for dir in "$ROOT"/.agents/skills/*/; do
        dir="${dir%/}"
        name="$(basename "$dir")"
        check_skill_directory "$name"
    done
    shopt -u nullglob
}

# The index lists tracked and staged files: a deleted entry disappears, a
# staged skill appears, and an ignored worktree cache never shows up. SKILL.md
# content is read from the same stage-0 index so worktree edits do not mask a
# staged violation.
check_skills_from_git() {
    local listing error_file path relative name
    local -a names=()
    listing="$(mktemp "${TMPDIR:-/tmp}/StatusTrioSkillsIndex.XXXXXX")" || {
        fail "cannot create a temporary file for the Git index"
        return
    }
    error_file="$(mktemp "${TMPDIR:-/tmp}/StatusTrioSkillsIndex.XXXXXX")" || {
        rm -f "$listing"
        fail "cannot create a temporary file for the Git index"
        return
    }
    if ! git -C "$ROOT" ls-files -z -- .agents/skills >"$listing" 2>"$error_file"; then
        fail "cannot list .agents/skills from the Git index: $(tr '\n' ' ' <"$error_file")"
        rm -f "$listing" "$error_file"
        return
    fi
    rm -f "$error_file"
    while IFS= read -r -d '' path; do
        relative="${path#.agents/skills/}"
        [[ "$relative" != "$path" ]] || continue
        [[ "$relative" == */* ]] || continue
        name="${relative%%/*}"
        if [[ -n "$name" ]]; then
            names+=("$name")
        fi
    done <"$listing"
    rm -f "$listing"

    if [[ ${#names[@]} -eq 0 ]]; then
        return
    fi
    while IFS= read -r name; do
        check_skill_directory_in_index "$name"
    done < <(printf '%s\n' "${names[@]}" | LC_ALL=C sort -u)
}

# 0 = Git work tree, 1 = no Git repository (scan the tree), 2 = an explicit
# failure was reported because repository metadata exists but cannot be read.
detect_git_work_tree() {
    local probe
    if probe="$(git -C "$ROOT" rev-parse --is-inside-work-tree 2>&1)"; then
        if [[ "$probe" == "true" ]]; then
            return 0
        fi
        return 1
    fi
    if [[ -e "$ROOT/.git" ]]; then
        fail "cannot read version control metadata in $ROOT: $probe"
    elif [[ "$probe" == *"not a git repository"* ]]; then
        return 1
    else
        fail "cannot query version control for $ROOT: $probe"
    fi
    return 2
}

check_skills() {
    local detected=0
    detect_git_work_tree || detected=$?
    case "$detected" in
        0) check_skills_from_git ;;
        1) check_skills_by_scanning ;;
        *) ;; # detect_git_work_tree already reported the failure.
    esac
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

    # A Git fixture keeps one ignored cache directory in the worktree. The
    # index names the real skills, so only a directory scan would report the
    # cache as a skill that lacks SKILL.md.
    make_git_fixture() {
        local dir="$1"
        make_fixture "$dir"
        git -C "$dir" init -q
        printf 'ignored-cache/\n' > "$dir/.gitignore"
        mkdir -p "$dir/.agents/skills/ignored-cache"
        printf '{"cached":true}\n' > "$dir/.agents/skills/ignored-cache/state.json"
        git -C "$dir" add -A
    }

    # Fixtures must not inherit a Git repository from TMPDIR.
    export GIT_CEILING_DIRECTORIES="$WORK_DIR"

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

    expect_failure_containing() {
        local label="$1" dir="$2" needle="$3"
        expect_failure "$label" "$dir"
        if ! grep -Fq "$needle" "$WORK_DIR/output.log"; then
            echo "self-test: $label failed without '$needle':" >&2
            cat "$WORK_DIR/output.log" >&2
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

    fixture="$WORK_DIR/git-ignored-cache"
    make_git_fixture "$fixture"
    if ! run_on "$fixture"; then
        echo "self-test: an ignored Git cache was reported as a skill:" >&2
        cat "$WORK_DIR/output.log" >&2
        exit 1
    fi

    fixture="$WORK_DIR/git-staged-skill"
    make_git_fixture "$fixture"
    mkdir -p "$fixture/.agents/skills/staged-new"
    printf 'name: staged-new\ndescription: fixture\n' \
        > "$fixture/.agents/skills/staged-new/SKILL.md"
    git -C "$fixture" add .agents/skills/staged-new/SKILL.md
    if ! run_on "$fixture"; then
        echo "self-test: a staged skill was reported missing:" >&2
        cat "$WORK_DIR/output.log" >&2
        exit 1
    fi

    fixture="$WORK_DIR/git-tracked-missing-skill"
    make_git_fixture "$fixture"
    mkdir -p "$fixture/.agents/skills/tracked-missing"
    printf 'notes\n' > "$fixture/.agents/skills/tracked-missing/README.md"
    git -C "$fixture" add .agents/skills/tracked-missing/README.md
    expect_failure_containing "tracked skill missing SKILL.md" "$fixture" \
        ".agents/skills/tracked-missing/SKILL.md is missing"

    fixture="$WORK_DIR/git-staged-name-mismatch"
    make_git_fixture "$fixture"
    mkdir -p "$fixture/.agents/skills/staged-mismatch"
    printf 'name: other-name\ndescription: fixture\n' \
        > "$fixture/.agents/skills/staged-mismatch/SKILL.md"
    git -C "$fixture" add .agents/skills/staged-mismatch/SKILL.md
    expect_failure_containing "staged skill name mismatch" "$fixture" \
        "declares name 'other-name'"

    # Git mode reads the stage-0 blob: a staged violation must fail even when
    # the worktree copy looks correct.
    fixture="$WORK_DIR/git-staged-bad-unstaged-good"
    make_git_fixture "$fixture"
    printf 'name: staged-bad\ndescription: fixture\n' \
        > "$fixture/.agents/skills/alpha/SKILL.md"
    git -C "$fixture" add .agents/skills/alpha/SKILL.md
    printf 'name: alpha\ndescription: fixture\n' \
        > "$fixture/.agents/skills/alpha/SKILL.md"
    expect_failure_containing "staged bad but unstaged good" "$fixture" \
        "declares name 'staged-bad'"

    # The inverse: an unstaged worktree violation is not what Git would
    # commit, so the staged-good tree stays clean.
    fixture="$WORK_DIR/git-staged-good-unstaged-bad"
    make_git_fixture "$fixture"
    printf 'name: worktree-bad\ndescription: fixture\n' \
        > "$fixture/.agents/skills/alpha/SKILL.md"
    if ! run_on "$fixture"; then
        echo "self-test: Git mode read the worktree instead of the stage-0 blob:" >&2
        cat "$WORK_DIR/output.log" >&2
        exit 1
    fi

    # --root may point at a tree nested inside a larger checkout. Only the
    # skills under that root belong to the check.
    fixture="$WORK_DIR/git-nested-root"
    mkdir -p "$fixture"
    git -C "$fixture" init -q
    mkdir -p "$fixture/.agents/skills/outer-missing"
    printf 'notes\n' > "$fixture/.agents/skills/outer-missing/README.md"
    make_fixture "$fixture/workspace"
    git -C "$fixture" add -A
    if ! run_on "$fixture/workspace"; then
        echo "self-test: a nested --root saw skills outside its tree:" >&2
        cat "$WORK_DIR/output.log" >&2
        exit 1
    fi
    printf 'name: nested-bad\ndescription: fixture\n' \
        > "$fixture/workspace/.agents/skills/alpha/SKILL.md"
    git -C "$fixture" add workspace/.agents/skills/alpha/SKILL.md
    expect_failure_containing "nested staged skill name mismatch" \
        "$fixture/workspace" "declares name 'nested-bad'"

    fixture="$WORK_DIR/git-unreadable-metadata"
    make_fixture "$fixture"
    printf 'gitdir: /nonexistent/status-trio-self-test\n' > "$fixture/.git"
    expect_failure_containing "unreadable Git metadata" "$fixture" "version control"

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
