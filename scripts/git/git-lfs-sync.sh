#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-lfs-sync.sh [<branch>]

git-sync-branch.sh for repositories with Git LFS: runs it without downloading
the LFS files of any commit on the way (GIT_LFS_SKIP_SMUDGE=1), then git lfs
pull downloads those of the result only, in submodules too. A commit whose LFS
object never reached the server (pushed with --no-verify, "LFS object not
found: [404]") therefore no longer stops the checkout or the pull, as long as
the upstream tip itself is complete, and a checkout which such an object
stopped halfway ("smudge filter lfs failed") gets cleaned up. Everything else
(rewritten upstream, what stops it) is up to git-sync-branch.sh, see its --help.

As a git command, link it as git-lfs-sync into a directory on PATH, e.g.
  ln -s "$PWD/scripts/git/git-lfs-sync.sh" ~/.local/bin/git-lfs-sync
  git lfs-sync master
EOF
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

case "${1:-}" in
    -h | --help)
        usage
        exit 0
        ;;
esac

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
GIT_LFS_SKIP_SMUDGE=1 "$SCRIPT_DIR/git-sync-branch.sh" "$@"

top=$(git rev-parse --show-toplevel)
cd -- "$top"
branch=$(git symbolic-ref --short HEAD)
remote=$(git config --get "branch.$branch.remote" || echo origin)
git lfs pull "$remote" || die "LFS files of $branch are missing on $remote (see above), the rest is up to date"
git submodule foreach --quiet --recursive git lfs pull
