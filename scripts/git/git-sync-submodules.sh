#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-sync-submodules.sh [--no-recursive] [repo-root]

Checks out every submodule recursively on the branch configured in its
parent repository's .gitmodules, then pulls that branch from origin.
Nested submodules are initialized only after their parent got pulled, so
submodules added on the parent's branch tip are picked up as well.

If a submodule has no branch but has "tag" configured instead, it is
checked out (detached) at that tag and left there, no pulling.

If neither branch nor tag is configured, the submodule is left untouched.

If the local branch shares no commit with origin/<branch> (the history got
rewritten and force-pushed), it is kept as backup/<branch>-<timestamp> and
reset to origin/<branch>, with a warning (an Azure Pipelines / GitHub Actions
warning too, when run there). Local changes stop the sync instead. A recorded
commit gone from its remote is left to git-init-submodules.sh, which checks
out the tag/branch tip instead, with a warning.

Options:
  --no-recursive  Pull branches only for the direct submodules of repo-root.
                  Nested submodules are checked out (detached) at the commits
                  recorded by their parent, as pushed to the server, so the
                  parents don't end up dirty.

repo-root defaults to the current working directory.
EOF
}

log() {
    echo "== $*"
}

warn() {
    echo "WARNING: $*" >&2
    if [[ "${TF_BUILD:-}" == True ]]; then
        echo "##vso[task.logissue type=warning]$*"
    elif [[ "${GITHUB_ACTIONS:-}" == true ]]; then
        echo "::warning::$*"
    fi
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

RECURSIVE=1
REPO_PATH=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        --no-recursive)
            RECURSIVE=0
            ;;
        -*)
            usage
            die "Unknown option: $1"
            ;;
        *)
            [[ -z "$REPO_PATH" ]] || {
                usage
                die "Expected at most one repo-root argument."
            }
            REPO_PATH="$1"
            ;;
    esac
    shift
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_PATH="${REPO_PATH:-$PWD}"
ROOT_DIR=$(git -C "$REPO_PATH" rev-parse --show-toplevel 2>/dev/null) || die "Not a git repository: $REPO_PATH"
cd "$ROOT_DIR"
log "Repository root: $ROOT_DIR"

if [[ ! -f ".gitmodules" ]]; then
    log "No .gitmodules. Nothing to do."
    exit 0
fi

# "git submodule update" on toplevel. When it fails, git-init-submodules.sh
# takes over: it replaces a recorded commit gone from its remote by the
# tag/branch tip, any other failure still fails there.
update_recorded() {
    local toplevel="$1" mode="$2"
    shift 2

    git -C "$toplevel" submodule update "$mode" --quiet "$@" 2>/dev/null && return 0
    bash "$SCRIPT_DIR/git-init-submodules.sh" "$toplevel" "$@"
}

# Checks out the local branch. When it shares no commit with FETCH_HEAD (the
# upstream history got rewritten), it is reset to FETCH_HEAD instead, without
# checking out the old history first, and the old branch stays as a backup.
checkout_branch() {
    local name="$1" path="$2" branch="$3" rc=0 backup

    git -C "$path" merge-base "refs/heads/$branch" FETCH_HEAD > /dev/null || rc=$?
    case "$rc" in
        0)
            git -C "$path" checkout --quiet "$branch"
            return 0
            ;;
        1) ;;
        *) die "$name: git merge-base failed in $path" ;;
    esac
    # A shallow clone may just lack the commits both share.
    [[ "$(git -C "$path" rev-parse --is-shallow-repository)" == false ]] ||
        die "$name: $branch shares no commit with origin/$branch in shallow $path, run git fetch --unshallow there and retry"
    [[ -z "$(git -C "$path" status --porcelain --untracked-files=no)" ]] ||
        die "$name: origin/$branch got rewritten and $path has local changes, commit or stash them and retry"

    backup="backup/$branch-$(date +%Y%m%d-%H%M%S)"
    git -C "$path" branch "$backup" "refs/heads/$branch"
    git -C "$path" checkout --quiet -B "$branch" FETCH_HEAD
    warn "$name: origin/$branch got rewritten, $branch reset to it, the old one kept as $backup"
}

sync_submodule() {
    local toplevel="$1" name="$2" path="$3" branch="" tag=""

    branch=$(git -C "$toplevel" config -f .gitmodules --get "submodule.$name.branch" 2>/dev/null || true)
    if [[ -n "$branch" ]]; then
        git -C "$path" fetch --quiet origin "$branch"
        if git -C "$path" show-ref --verify --quiet "refs/heads/$branch"; then
            checkout_branch "$name" "$path" "$branch"
        else
            git -C "$path" checkout --quiet -b "$branch" --track "origin/$branch"
        fi

        git -C "$path" merge --ff-only --quiet FETCH_HEAD
        log "$name: $branch @ $(git -C "$path" rev-parse --short HEAD)"
        return 0
    fi

    # A tag pin needs no action here: "git submodule update" in sync_tree
    # already checked out the exact commit recorded in the superproject, and
    # tags don't move. This is just an informational log line.
    tag=$(git -C "$toplevel" config -f .gitmodules --get "submodule.$name.tag" 2>/dev/null || true)
    if [[ -n "$tag" ]]; then
        log "$name: pinned @ $tag ($(git -C "$path" rev-parse --short HEAD))"
        return 0
    fi

    log "$name: SKIP, no branch or tag configured in $toplevel/.gitmodules"
}

# Puts the submodules below toplevel on the commits recorded by their parents.
# "update = none" submodules don't get cloned, but the ones already checked out
# are moved as well (--checkout), otherwise they stay behind and leave their
# parent dirty.
checkout_recorded() {
    local toplevel="$1" sm_path

    git -C "$toplevel" submodule sync --quiet
    update_recorded "$toplevel" --init

    # shellcheck disable=SC2016 # $sm_path is expanded by git submodule foreach
    while IFS= read -r sm_path; do
        update_recorded "$toplevel" --checkout -- "$sm_path"
        checkout_recorded "$toplevel/$sm_path"
    done < <(git -C "$toplevel" submodule foreach --quiet 'printf "%s\n" "$sm_path"')
}

# Goes one level at a time: a submodule's children are read from its
# .gitmodules only after it got moved to its branch tip, since the tip may
# add, drop or re-pin nested submodules compared to the recorded commit.
# With --no-recursive the children are put on the commits recorded by that
# tip instead of being moved to their own branch tips.
sync_tree() {
    local toplevel="$1" name sm_path

    git -C "$toplevel" submodule sync --quiet
    update_recorded "$toplevel" --init

    # shellcheck disable=SC2016 # $name and $sm_path are expanded by git submodule foreach
    while IFS=$'\t' read -r name sm_path; do
        sync_submodule "$toplevel" "$name" "$toplevel/$sm_path"
        if [[ "$RECURSIVE" == 1 ]]; then
            sync_tree "$toplevel/$sm_path"
        else
            checkout_recorded "$toplevel/$sm_path"
        fi
    done < <(git -C "$toplevel" submodule foreach --quiet 'printf "%s\t%s\n" "$name" "$sm_path"')
}

sync_tree "$ROOT_DIR"

log "DONE"
