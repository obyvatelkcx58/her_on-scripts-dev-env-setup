#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-repos-status.sh [-d|--dirty-only] [-f|--fetch] [dir]

Prints one line for every git repository directly under dir (not recursive):
its current branch and what is not committed or pushed yet, i.e. staged,
modified, untracked and conflicted files, commits ahead of / behind the
upstream, branch without upstream. Directories which are not git
repositories are skipped.

Without --fetch, ahead / behind compare with the upstream as it was fetched
last time.

Options:
  -d, --dirty-only  List only the repositories which are not clean.
  -f, --fetch       Fetch every repository first (8 at a time), so ahead /
                    behind are up to date. Only remote-tracking branches are
                    updated. Nothing is prompted for: a repository whose remote
                    asks for a password or passphrase gets "fetch failed: ...".

dir defaults to the current working directory.
EOF
}

log() {
    echo "== $*"
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

DIRTY_ONLY=0
FETCH=0
ROOT=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        -d | --dirty-only)
            DIRTY_ONLY=1
            ;;
        -f | --fetch)
            FETCH=1
            ;;
        -*)
            usage
            die "Unknown option: $1"
            ;;
        *)
            [[ -z "$ROOT" ]] || {
                usage
                die "Expected at most one dir argument."
            }
            ROOT="$1"
            ;;
    esac
    shift
done

ROOT="${ROOT:-$PWD}"
[[ -d "$ROOT" ]] || die "Not a directory: $ROOT"

RED="" GREEN="" RESET=""
if [[ -t 1 ]]; then
    RED=$'\e[31m' GREEN=$'\e[32m' RESET=$'\e[0m'
fi

# Prints "branch<TAB>status" of the repository, status is "clean" or a comma separated list.
repo_status() {
    local line branch="" oid="" upstream="" ab="" ahead behind status err
    local staged=0 modified=0 untracked=0 conflicts=0
    local -a flags=()

    if [[ "$FETCH" == 1 ]] && ! err=$(git -C "$1" fetch --quiet 2>&1); then
        flags+=("fetch failed: ${err%%$'\n'*}")
    fi

    while IFS= read -r line; do
        case "$line" in
            "# branch.oid "*) oid="${line#\# branch.oid }" ;;
            "# branch.head "*) branch="${line#\# branch.head }" ;;
            "# branch.upstream "*) upstream="${line#\# branch.upstream }" ;;
            "# branch.ab "*) ab="${line#\# branch.ab }" ;;
            "1 "* | "2 "*)
                # "1 XY ...": X is the staged, Y the unstaged state, "." means unchanged.
                if [[ "${line:2:1}" != . ]]; then staged=$((staged + 1)); fi
                if [[ "${line:3:1}" != . ]]; then modified=$((modified + 1)); fi
                ;;
            "u "*) conflicts=$((conflicts + 1)) ;;
            "? "*) untracked=$((untracked + 1)) ;;
        esac
    done < <(git -C "$1" status --porcelain=v2 --branch 2>/dev/null)

    if [[ -z "$branch" ]]; then
        # e.g. "fatal: detected dubious ownership in repository at ..."
        printf '?\t%s\n' "$(git -C "$1" status 2>&1 | head -n 1)"
        return 0
    fi
    if [[ "$branch" == "(detached)" ]]; then branch="(detached ${oid:0:7})"; fi

    if [[ "$conflicts" -gt 0 ]]; then flags+=("$conflicts conflicted"); fi
    if [[ "$staged" -gt 0 ]]; then flags+=("$staged staged"); fi
    if [[ "$modified" -gt 0 ]]; then flags+=("$modified modified"); fi
    if [[ "$untracked" -gt 0 ]]; then flags+=("$untracked untracked"); fi
    if [[ -n "$ab" ]]; then
        # ab is "+<ahead> -<behind>"
        read -r ahead behind <<< "${ab//[+-]/}"
        if [[ "$ahead" -gt 0 ]]; then flags+=("ahead $ahead"); fi
        if [[ "$behind" -gt 0 ]]; then flags+=("behind $behind"); fi
    elif [[ -n "$upstream" ]]; then
        flags+=("upstream $upstream gone")
    elif [[ "$branch" != "(detached"* ]]; then
        flags+=("no upstream")
    fi

    status=$(printf '%s, ' "${flags[@]}")
    status="${status%, }"
    printf '%s\t%s\n' "$branch" "${status:-clean}"
}

REPOS=()
for dir in "$ROOT"/*/; do
    if [[ -e "$dir.git" ]]; then REPOS+=("${dir%/}"); fi
done
[[ ${#REPOS[@]} -gt 0 ]] || die "No git repositories directly under: $ROOT"

if [[ "$FETCH" == 1 ]]; then
    log "Fetching ${#REPOS[@]} repositories..."
    # Parallel fetches must not wait for a password or passphrase nobody can type in.
    export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never
    export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}"
fi

TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT

# 8 repositories at a time, each one writes its line into $TMP/<index> to keep the order.
for i in "${!REPOS[@]}"; do
    if [[ "$i" -ge 8 ]]; then wait -n || true; fi
    repo_status "${REPOS[i]}" > "$TMP/$i" &
done
wait

NAMES=()
BRANCHES=()
STATUSES=()
for i in "${!REPOS[@]}"; do
    IFS=$'\t' read -r branch status < "$TMP/$i"
    if [[ "$DIRTY_ONLY" == 1 && "$status" == clean ]]; then continue; fi
    NAMES+=("${REPOS[i]##*/}")
    BRANCHES+=("$branch")
    STATUSES+=("$status")
done
[[ ${#NAMES[@]} -gt 0 ]] || log "All ${#REPOS[@]} repositories are clean."

NAME_W=0
BRANCH_W=0
for i in "${!NAMES[@]}"; do
    if [[ ${#NAMES[i]} -gt $NAME_W ]]; then NAME_W=${#NAMES[i]}; fi
    if [[ ${#BRANCHES[i]} -gt $BRANCH_W ]]; then BRANCH_W=${#BRANCHES[i]}; fi
done

for i in "${!NAMES[@]}"; do
    color="$RED"
    if [[ "${STATUSES[i]}" == clean ]]; then color="$GREEN"; fi
    printf "%-${NAME_W}s  %-${BRANCH_W}s  %s%s%s\n" \
        "${NAMES[i]}" "${BRANCHES[i]}" "$color" "${STATUSES[i]}" "$RESET"
done
