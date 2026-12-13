#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKIP_DIRS=()

usage() {
    cat <<EOF
Usage: $(basename "$0") [--use-cwd] [--skip DIR]...

Fix .sh, .ps1, .lua, .js, .ts and .py script line endings and executable permissions.
Git submodules and other nested repositories under the root are skipped.

Options:
  -c, --use-cwd  Use the current working directory as the root.
  --skip DIR     Skip a directory relative to the root. Can be repeated.
  -h, --help     Show this help.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -c|--use-cwd)
            ROOT_DIR="$(pwd)"
            shift
            ;;
        --skip)
            if [[ $# -lt 2 ]]; then
                echo "Missing value for --skip" >&2
                exit 2
            fi
            SKIP_DIRS+=("${2#./}")
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            SKIP_DIRS+=("${1#./}")
            shift
            ;;
    esac
done

for skip_dir in "$@"; do
    SKIP_DIRS+=("${skip_dir#./}")
done

find_pruned() {
    local find_args=("$ROOT_DIR")
    local skip_dir

    for skip_dir in "${SKIP_DIRS[@]}"; do
        skip_dir="${skip_dir%/}"
        find_args+=(-path "$ROOT_DIR/$skip_dir" -prune -o)
    done

    find "${find_args[@]}" \( -path "*/build" -o -path "*/dist" -o -path "*/target" \) -prune -o "$@"
}

find_scripts() {
    find_pruned -path "*/.git" -prune -o -type f \
        \( -name "*.sh" -o -name "*.ps1" -o -name "*.lua" -o -name "*.js" -o -name "*.ts" -o -name "*.py" \) "$@"
}

# Submodules (and other nested repositories) are fixed in their own repository, touching them
# from here would leave them dirty.
while IFS= read -r -d '' git_path; do
    git_path="${git_path%/.git}"
    SKIP_DIRS+=("${git_path#"$ROOT_DIR/"}")
done < <(find_pruned -path "*/.git" -prune ! -path "$ROOT_DIR/.git" -print0)

find_scripts -print -exec chmod +x {} +
echo "Scripts are executable"

# CRLF to LF
find_scripts -print -exec dos2unix {} +
