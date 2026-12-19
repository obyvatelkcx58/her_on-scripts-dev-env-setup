#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-lfs-sync.sh [<branch>]

Switches to <branch> (default: the current one) and fast-forwards it to its
upstream without downloading the Git LFS files of the commits in between, then
downloads the LFS files of the result only. A commit whose LFS object never
reached the server (pushed with --no-verify, "LFS object not found: [404]")
therefore no longer stops the checkout or the pull, as long as the upstream tip
itself is complete.

It also cleans up after a checkout or pull which such an object stopped halfway
("smudge filter lfs failed"): the files left behind are identical to <branch>
or its upstream, so overwriting them loses nothing. Anything else stops it
before anything changes: staged changes, other local edits, untracked files in
the way, commits of <branch> or of a detached HEAD which the upstream lacks.

Steps: git fetch, git checkout -B <branch> <upstream> without LFS downloads,
git submodule update --init --recursive, git lfs pull.

As a git command, link it as git-lfs-sync into a directory on PATH, e.g.
  ln -s "$PWD/scripts/git/git-lfs-sync.sh" ~/.local/bin/git-lfs-sync
  git lfs-sync master
EOF
}

log() {
    echo "== $*"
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
    -*) die "Unknown option: $1" ;;
esac
[[ $# -le 1 ]] || die "Too many arguments, see --help"

top=$(git rev-parse --show-toplevel)
cd -- "$top"

branch=${1:-}
if [[ -z $branch ]]; then
    branch=$(git symbolic-ref --quiet --short HEAD) || die "Detached HEAD: give the branch, e.g. git-lfs-sync.sh master"
fi
remote=$(git config --get "branch.$branch.remote" || echo origin)
git fetch --quiet "$remote"
upstream=$(git rev-parse --symbolic-full-name "$branch@{upstream}" 2> /dev/null || echo "refs/remotes/$remote/$branch")
git rev-parse --verify --quiet "$upstream^{commit}" > /dev/null || die "No upstream $upstream"
old=$upstream
if git rev-parse --verify --quiet "refs/heads/$branch" > /dev/null; then
    git merge-base --is-ancestor "refs/heads/$branch" "$upstream" ||
        die "$branch has commits that $upstream lacks: merge or rebase it yourself"
    old=refs/heads/$branch
fi
git symbolic-ref --quiet HEAD > /dev/null ||
    [[ -n $(git for-each-ref --count=1 --contains HEAD refs/heads refs/remotes refs/tags) ]] ||
    die "The detached HEAD has commits no branch or tag has: put them on a branch first"
git diff --cached --quiet --ignore-submodules HEAD -- || die "Staged changes: commit or stash them first"

# File $2 of the working tree has exactly its content in commit $1.
same() {
    local hash
    hash=$(git hash-object -- "$2" 2> /dev/null) || return 1
    [[ $hash == "$(git rev-parse --verify --quiet "$1:$2")" ]]
}

# A parent directory of $1 is a file in the upstream, so the checkout would delete $1.
under_upstream_file() {
    local dir=$1
    while [[ $dir == */* ]]; do
        dir=${dir%/*}
        [[ $(git cat-file -t "$upstream:$dir" 2> /dev/null) != blob ]] || return 0
    done
    return 1
}

force=()
leftovers=()
while IFS= read -r -d '' path; do
    [[ -e $path || -L $path ]] || continue # missing: no content to lose
    same "$old" "$path" || same "$upstream" "$path" || die "Local change in $path: commit or stash it first"
    force=(--force)
done < <(git diff -z --name-only --ignore-submodules HEAD --)
while IFS= read -r -d '' path; do
    ! under_upstream_file "$path" || die "Untracked $path is in the way: move it first"
    if git cat-file -e "$upstream:$path" 2> /dev/null; then # in the way of the checkout
        same "$old" "$path" || same "$upstream" "$path" || die "Untracked $path is in the way: move it first"
        force=(--force)
    elif [[ $old != "$upstream" ]] && same "$old" "$path"; then # left behind, gone from the upstream
        leftovers+=("$path")
    fi
done < <(git ls-files -z --others --exclude-standard)
if [[ ${#force[@]} -gt 0 || ${#leftovers[@]} -gt 0 ]]; then
    log "Replacing files an interrupted checkout left behind (identical to $old or $upstream)"
fi

GIT_LFS_SKIP_SMUDGE=1 git checkout "${force[@]}" -B "$branch" "$upstream"
[[ ${#leftovers[@]} -eq 0 ]] || rm -f -- "${leftovers[@]}"
git submodule update --init --recursive
git lfs pull "$remote" || die "LFS files of $upstream are missing on $remote (see above), the rest is up to date"
git status --short --branch
