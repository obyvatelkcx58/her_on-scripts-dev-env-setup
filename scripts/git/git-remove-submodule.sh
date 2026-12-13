#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-submodule-remove.sh <repo-root> <submodule-name>

Removes a git submodule, commits the removal, and force-pushes the target branch.
EOF
}

log() {
    echo "== $*"
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

CURRENT_DIR=$(pwd)

cleanup() {
    cd "$CURRENT_DIR" >/dev/null 2>&1 || true
}

trap cleanup EXIT SIGINT SIGTERM

ROOT_DIR="."
SUBMODULE_NAME=""

if [[ $# -ne 2 ]]; then
    usage
    exit 1
fi

ROOT_DIR="$1"
SUBMODULE_NAME="$2"

ROOT_DIR=$(git -C "$ROOT_DIR" rev-parse --show-toplevel 2>/dev/null) || die "Could not resolve repository root from: $ROOT_DIR"
cd "$ROOT_DIR"

SUBMODULE_NAME="${SUBMODULE_NAME#./}"
SUBMODULE_NAME="${SUBMODULE_NAME%/}"

if [[ -z "$SUBMODULE_NAME" ]]; then
    usage
    exit 1
fi

CURRENT_BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)
[[ "$CURRENT_BRANCH_NAME" != "HEAD" ]] || die "Detached HEAD detected. Check out the target branch first."

git rev-parse --git-dir >/dev/null 2>&1 || die "Not inside a git repository: $ROOT_DIR"
git remote get-url origin >/dev/null 2>&1 || die "Remote 'origin' is not configured."

if ! git diff --cached --quiet --ignore-submodules --; then
    die "The index already contains staged changes. Commit or unstage them before running this script."
fi

declare -A SUBMODULE_SECTIONS=()
declare -A MODULE_DIR_NAMES=()
FOUND_SUBMODULE_METADATA="false"
SUBMODULE_PATH=""
SUBMODULE_SECTION="submodule.$SUBMODULE_NAME"

find_submodule_path_in_file() {
    local config_file="$1"

    [[ -f "$config_file" ]] || return 0

    git config -f "$config_file" --get "$SUBMODULE_SECTION.path" 2>/dev/null || true
}

cleanup_empty_module_parents() {
    local module_name="$1"
    local parent_dir=""

    parent_dir=$(dirname ".git/modules/$module_name")

    while [[ "$parent_dir" == .git/modules/* ]]; do
        rmdir "$parent_dir" 2>/dev/null || break
        parent_dir=$(dirname "$parent_dir")
    done
}

SUBMODULE_PATH=$(find_submodule_path_in_file ".gitmodules")

if [[ -n "$SUBMODULE_PATH" ]]; then
    FOUND_SUBMODULE_METADATA="true"
else
    SUBMODULE_PATH=$(git config --get "$SUBMODULE_SECTION.path" 2>/dev/null || true)
    [[ -n "$SUBMODULE_PATH" ]] && FOUND_SUBMODULE_METADATA="true"
fi

SUBMODULE_PATH="${SUBMODULE_PATH#./}"
SUBMODULE_PATH="${SUBMODULE_PATH%/}"

if [[ -z "$SUBMODULE_PATH" && -e "$SUBMODULE_NAME" ]]; then
    SUBMODULE_PATH="$SUBMODULE_NAME"
fi

SUBMODULE_SECTIONS["$SUBMODULE_SECTION"]=1
MODULE_DIR_NAMES["$SUBMODULE_NAME"]=1

if [[ -n "$SUBMODULE_PATH" ]]; then
    MODULE_DIR_NAMES["$SUBMODULE_PATH"]=1
fi

MODULE_DIR_EXISTS="false"
for module_name in "${!MODULE_DIR_NAMES[@]}"; do
    if [[ -d ".git/modules/$module_name" ]]; then
        MODULE_DIR_EXISTS="true"
        break
    fi
done

if [[ -z "$SUBMODULE_PATH" ]]; then
    die "Could not resolve path for submodule name: $SUBMODULE_NAME"
fi

if [[ ! -e "$SUBMODULE_PATH" && "$MODULE_DIR_EXISTS" != "true" && "$FOUND_SUBMODULE_METADATA" != "true" ]]; then
    die "Submodule name is not present and no submodule metadata was found for: $SUBMODULE_NAME"
fi

log "Repository root: $ROOT_DIR"
log "Removing submodule: $SUBMODULE_NAME"
log "Resolved path: $SUBMODULE_PATH"
log "Target branch: $CURRENT_BRANCH_NAME"

git submodule deinit -f -- "$SUBMODULE_PATH" || true
git rm -f -- "$SUBMODULE_PATH" || true
rm -rf -- "$SUBMODULE_PATH"

for module_name in "${!MODULE_DIR_NAMES[@]}"; do
    rm -rf -- ".git/modules/$module_name"
    cleanup_empty_module_parents "$module_name"
done

for section in "${!SUBMODULE_SECTIONS[@]}"; do
    if [[ -f ".gitmodules" ]]; then
        git config -f .gitmodules --remove-section "$section" 2>/dev/null || true
    fi

    git config --remove-section "$section" 2>/dev/null || true
done

if [[ -f ".gitmodules" ]]; then
    if ! git config -f .gitmodules --name-only --get-regexp '^submodule\..*\.path$' >/dev/null 2>&1; then
        rm -f .gitmodules
    fi
fi

if git ls-files --error-unmatch .gitmodules >/dev/null 2>&1 || [[ -f ".gitmodules" ]]; then
    git add -A -- .gitmodules
fi

if git diff --cached --quiet --exit-code; then
    log "No staged changes after cleanup. Skipping commit and push."
    exit 0
fi

git commit -m "remove submodule: $SUBMODULE_NAME"

log "Force pushing to origin/$CURRENT_BRANCH_NAME"
git push origin "$CURRENT_BRANCH_NAME" --force-with-lease

log "DONE"
