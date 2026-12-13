#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-init-submodules.sh [--depth <n>] [repo-root] [-- <path> ...]

Does what "git submodule update --init --recursive" does: checks out every
submodule, nested ones included, at the commit recorded by its parent.

When a recorded commit is gone from the submodule's remote (its history got
rewritten and force-pushed), it does not fail. It checks out the "tag"
configured in the parent's .gitmodules, else the tip of the configured
"branch", else the tip of the remote's default branch, and prints a warning
(an Azure Pipelines / GitHub Actions warning too, when run there). The parent
then shows the submodule as modified: commit it to record the new commit.

Any other failure (no access, unknown host, local changes in the way) fails
as usual.

Options:
  --depth <n>  Shallow clones / fetches, passed on to git.
  <path> ...   Only these submodules of repo-root (their nested ones still
               all), checked out even when "update = none". Without paths,
               "update = none" submodules are skipped, like git does.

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

DEPTH=()
REPO_PATH=""
PATHS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        --depth)
            [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || die "--depth needs a positive number."
            DEPTH=(--depth "$2")
            shift
            ;;
        --)
            shift
            PATHS=("$@")
            break
            ;;
        -*)
            usage
            die "Unknown option: $1"
            ;;
        *)
            [[ -z "$REPO_PATH" ]] || {
                usage
                die "Expected at most one repo-root argument, put submodule paths after --."
            }
            REPO_PATH="$1"
            ;;
    esac
    shift
done

REPO_PATH="${REPO_PATH:-$PWD}"
ROOT_DIR=$(git -C "$REPO_PATH" rev-parse --show-toplevel 2>/dev/null) || die "Not a git repository: $REPO_PATH"
log "Repository root: $ROOT_DIR"

# Prints "<name><TAB><path>" for each submodule of toplevel in its .gitmodules,
# limited to the given paths if any.
list_submodules() {
    local toplevel="$1" key sm_path wanted
    shift

    [[ -f "$toplevel/.gitmodules" ]] || return 0
    while read -r key sm_path; do
        if [[ $# -gt 0 ]]; then
            for wanted in "$@"; do
                [[ "${wanted%/}" == "$sm_path" ]] && break
            done
            [[ "${wanted%/}" == "$sm_path" ]] || continue
        fi
        key="${key#submodule.}"
        printf '%s\t%s\n' "${key%.path}" "$sm_path"
    done < <(git -C "$toplevel" config -f .gitmodules --get-regexp '^submodule\..*\.path$')
}

init_submodule() {
    local toplevel="$1" name="$2" sm_path="$3" dir="$1/$3" err recorded tag branch ref target
    shift 3

    if err=$(git -C "$toplevel" submodule update --init --quiet "${DEPTH[@]}" "$@" -- "$sm_path" 2>&1); then
        if [[ -e "$dir/.git" ]]; then
            log "$name: $(git -C "$dir" rev-parse --short HEAD)"
        else
            log "$name: SKIP, update = none"
        fi
        return 0
    fi

    # Falls back only when the clone is there and lacks just the recorded commit.
    recorded=$(git -C "$toplevel" ls-files --stage -- "$sm_path" | cut -d' ' -f2)
    if [[ ! -e "$dir/.git" || -z "$recorded" ]] || git -C "$dir" cat-file -e "$recorded^{commit}" 2>/dev/null; then
        printf '%s\n' "$err" >&2
        die "$name: git submodule update failed in $toplevel"
    fi

    tag=$(git -C "$toplevel" config -f .gitmodules --get "submodule.$name.tag" || true)
    branch=$(git -C "$toplevel" config -f .gitmodules --get "submodule.$name.branch" || true)
    if [[ -n "$tag" ]]; then
        ref="refs/tags/$tag" target="tag $tag"
    else
        ref="${branch:-HEAD}" target="${branch:-the default branch}"
    fi
    # Not "git submodule update --remote": it skips the checkout when the fresh
    # clone's HEAD already is the branch tip, leaving the submodule empty.
    git -C "$dir" fetch --quiet "${DEPTH[@]}" origin "$ref"
    git -C "$dir" checkout --quiet --detach FETCH_HEAD
    warn "$name: recorded commit ${recorded:0:7} is gone from its remote, checked out $target @ $(git -C "$dir" rev-parse --short HEAD) instead. Commit $sm_path in $toplevel to record it."
}

init_tree() {
    local toplevel="$1" name sm_path checkout=()
    shift
    [[ $# -gt 0 ]] && checkout=(--checkout)

    git -C "$toplevel" submodule sync --quiet -- "$@"
    while IFS=$'\t' read -r name sm_path; do
        init_submodule "$toplevel" "$name" "$sm_path" "${checkout[@]}"
        if [[ -e "$toplevel/$sm_path/.git" ]]; then
            init_tree "$toplevel/$sm_path"
        fi
    done < <(list_submodules "$toplevel" "$@")
}

for sm_path in "${PATHS[@]}"; do
    [[ -n "$(list_submodules "$ROOT_DIR" "$sm_path")" ]] || die "Not a submodule in $ROOT_DIR/.gitmodules: $sm_path"
done

init_tree "$ROOT_DIR" "${PATHS[@]}"

log "DONE"
