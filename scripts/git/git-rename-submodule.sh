#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-rename-submodule.sh <repo-root> <submodule> <new-path>

Moves a git submodule to <new-path> and renames it to match, as if it had been
added there: its folder, its section in .gitmodules and .git/config and its
git directory under .git/modules. The folder may be named differently than the
repository it holds (third_party/foo -> deps/bar).

Nothing is cloned again: the checked out commit, local changes and nested
submodules stay as they are. <submodule> is its name or its current path,
<new-path> is relative to repo-root. Folders above <new-path> are created,
the ones the move leaves empty are removed.

The rename is staged, like "git mv" does: nothing is committed or pushed. Fix
what refers to the old path (Makefile, CI, docs) and commit it all together.

Other clones get it as a new submodule: after their pull, "git submodule
update --init" clones it at <new-path>, and the old folder stays behind for
them to delete. To move the folder only and keep the name, use "git mv".
EOF
}

log() {
    echo "== $*"
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

# Prints "<name><TAB><path>" for each submodule in the .gitmodules of toplevel.
list_submodules() {
    local toplevel="$1" entry key

    [[ -f "$toplevel/.gitmodules" ]] || return 0
    while IFS= read -r -d '' entry; do
        key="${entry%%$'\n'*}"
        key="${key#submodule.}"
        printf '%s\t%s\n' "${key%.path}" "${entry#*$'\n'}"
    done < <(git config -f "$toplevel/.gitmodules" -z --get-regexp '^submodule\..*\.path$')
}

# Whether one of the two is the other, or lies inside it.
overlap() {
    [[ "$1/" == "$2/"* || "$2/" == "$1/"* ]]
}

# Removes the folders left empty above base/path, never base itself.
prune_empty_parents() {
    local base="$1" dir

    dir=$(dirname "$2")
    while [[ "$dir" != . ]] && rmdir -- "$base/$dir" 2>/dev/null; do
        dir=$(dirname "$dir")
    done
}

# Points the working tree of a submodule and its git directory at each other again, with
# relative paths as git does, then those of the submodules checked out inside it: their git
# directories moved along with its own.
connect() {
    local worktree="$1" git_dir="$2" name sm_path

    # Not checked out, or a clone of its own which keeps its git directory inside.
    [[ -f "$worktree/.git" && -d "$git_dir" ]] || return 0
    printf 'gitdir: %s\n' "$(realpath --relative-to="$worktree" "$git_dir")" > "$worktree/.git"
    git config -f "$git_dir/config" core.worktree "$(realpath --relative-to="$git_dir" "$worktree")"

    while IFS=$'\t' read -r name sm_path; do
        connect "$worktree/$sm_path" "$git_dir/modules/$name"
    done < <(list_submodules "$worktree")
}

ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        -*)
            usage
            die "Unknown option: $1"
            ;;
        *)
            ARGS+=("$1")
            ;;
    esac
    shift
done

[[ ${#ARGS[@]} -eq 3 ]] || {
    usage
    die "Expected <repo-root> <submodule> <new-path>."
}

ROOT_DIR=$(git -C "${ARGS[0]}" rev-parse --show-toplevel 2>/dev/null) ||
    die "Not a git repository: ${ARGS[0]}"
cd "$ROOT_DIR"

SUBMODULE="${ARGS[1]#./}"
SUBMODULE="${SUBMODULE%/}"
NEW_PATH="${ARGS[2]#./}"
NEW_PATH="${NEW_PATH%/}"

# No empty, "." or ".." part, no leading "/": git refuses such a submodule name.
[[ ! "/$NEW_PATH/" =~ /(\.\.?)?/ ]] ||
    die "Give <new-path> relative to the repository root, without . or .. in it: ${ARGS[2]}"

OLD_NAME="$SUBMODULE"
OLD_PATH=$(git config -f .gitmodules --get "submodule.$SUBMODULE.path" 2>/dev/null || true)
if [[ -z "$OLD_PATH" ]]; then
    OLD_NAME=""
    while IFS=$'\t' read -r name sm_path; do
        [[ "$sm_path" != "$SUBMODULE" ]] || OLD_NAME="$name" OLD_PATH="$sm_path"
    done < <(list_submodules .)
fi
[[ -n "$OLD_NAME" ]] || die "Not a submodule in $ROOT_DIR/.gitmodules: $SUBMODULE"

if [[ "$NEW_PATH" == "$OLD_PATH" && "$NEW_PATH" == "$OLD_NAME" ]]; then
    log "$OLD_NAME is named and placed like that already. Nothing to do."
    exit 0
fi

git diff --quiet -- .gitmodules ||
    die ".gitmodules has unstaged changes. Stage or stash them first."
[[ "$NEW_PATH" == "$OLD_PATH" || ! -e "$NEW_PATH" && ! -L "$NEW_PATH" ]] ||
    die "Already exists: $NEW_PATH"

# Neither the folders of two submodules nor their git directories, which are named after them,
# can be inside one another.
while IFS=$'\t' read -r name sm_path; do
    if [[ "$name" == "$OLD_NAME" ]]; then
        [[ "$name" == "$NEW_PATH" ]] || ! overlap "$NEW_PATH" "$name" ||
            die "$NEW_PATH and the name $name are inside one another, rename it in two steps."
    elif overlap "$NEW_PATH" "$name" || overlap "$NEW_PATH" "$sm_path"; then
        die "$NEW_PATH collides with the submodule $name ($sm_path)."
    fi
done < <(list_submodules .)

MODULES_DIR=$(git rev-parse --git-path modules)
# Left behind by a removed submodule, or of a submodule that another branch has.
if [[ "$NEW_PATH" != "$OLD_NAME" ]]; then
    if [[ -e "$MODULES_DIR/$NEW_PATH" ]] ||
        git config --local --get "submodule.$NEW_PATH.url" > /dev/null; then
        die "This clone knows a submodule named $NEW_PATH already (.git/config, $MODULES_DIR)."
    fi
fi

log "Repository root: $ROOT_DIR"
log "Renaming submodule: $OLD_NAME ($OLD_PATH)"
log "New name and path: $NEW_PATH"

if [[ "$NEW_PATH" != "$OLD_PATH" ]]; then
    mkdir -p -- "$(dirname "$NEW_PATH")"
    git mv -- "$OLD_PATH" "$NEW_PATH" || {
        prune_empty_parents . "$NEW_PATH"
        die "git mv failed, nothing got renamed."
    }
    prune_empty_parents . "$OLD_PATH"
fi

if [[ "$NEW_PATH" != "$OLD_NAME" ]]; then
    git config -f .gitmodules --rename-section "submodule.$OLD_NAME" "submodule.$NEW_PATH"
    git add -- .gitmodules
    # Not there when the submodule was never initialized in this clone.
    git config --rename-section "submodule.$OLD_NAME" "submodule.$NEW_PATH" 2>/dev/null || true

    if [[ -d "$MODULES_DIR/$OLD_NAME" ]]; then
        mkdir -p -- "$(dirname "$MODULES_DIR/$NEW_PATH")"
        mv -- "$MODULES_DIR/$OLD_NAME" "$MODULES_DIR/$NEW_PATH"
        prune_empty_parents "$MODULES_DIR" "$OLD_NAME"
        connect "$NEW_PATH" "$MODULES_DIR/$NEW_PATH"
    fi
fi

log "Staged, not committed."
[[ "$NEW_PATH" == "$OLD_PATH" ]] || log "Before the commit, fix what refers to $OLD_PATH."
log "DONE"
