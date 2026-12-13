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

REPO_PATH="${REPO_PATH:-$PWD}"
ROOT_DIR=$(git -C "$REPO_PATH" rev-parse --show-toplevel 2>/dev/null) || die "Not a git repository: $REPO_PATH"
cd "$ROOT_DIR"
log "Repository root: $ROOT_DIR"

if [[ ! -f ".gitmodules" ]]; then
    log "No .gitmodules. Nothing to do."
    exit 0
fi

sync_submodule() {
    local toplevel="$1" name="$2" path="$3" branch="" tag=""

    branch=$(git -C "$toplevel" config -f .gitmodules --get "submodule.$name.branch" 2>/dev/null || true)
    if [[ -n "$branch" ]]; then
        if git -C "$path" show-ref --verify --quiet "refs/heads/$branch"; then
            git -C "$path" checkout --quiet "$branch"
        else
            git -C "$path" fetch --quiet origin "$branch"
            git -C "$path" checkout --quiet -b "$branch" --track "origin/$branch"
        fi

        git -C "$path" pull --ff-only --quiet origin "$branch"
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
    git -C "$toplevel" submodule update --init --quiet

    # shellcheck disable=SC2016 # $sm_path is expanded by git submodule foreach
    while IFS= read -r sm_path; do
        git -C "$toplevel" submodule update --checkout --quiet -- "$sm_path"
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
    git -C "$toplevel" submodule update --init --quiet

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
