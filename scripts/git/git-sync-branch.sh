#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-sync-branch.sh [<branch>]

Switches to <branch> (default: the current one) and brings it to its upstream
where a plain git checkout / git pull gets stuck, without losing local work:
- The upstream history got rewritten and force-pushed (<branch> shares no
  commit with it, git pull says "refusing to merge unrelated histories"):
  <branch> is kept as backup/<branch>-<timestamp> and reset to the upstream,
  like git-sync-submodules.sh does for submodules.
- A checkout or pull got stopped halfway, e.g. by a failing filter such as a
  missing Git LFS object (see git-lfs-sync.sh): the files it left behind are
  identical to <branch> or its upstream, so overwriting them loses nothing.
- Submodules added or removed upstream: the checkout does not recurse into
  them, git submodule update --init --recursive follows. Folders of removed
  submodules stay on disk as untracked ones.

Anything else stops it before anything changes: staged changes, other local
edits, untracked files in the way, commits of <branch> on top of a history it
shares with the upstream (merge or rebase those yourself), commits of a
detached HEAD or checked out in a submodule which no branch or tag has. Edits
inside submodules are never touched.

As a git command, link it as git-sync-branch into a directory on PATH, e.g.
  ln -s "$PWD/scripts/git/git-sync-branch.sh" ~/.local/bin/git-sync-branch
  git sync-branch master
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
    branch=$(git symbolic-ref --quiet --short HEAD) || die "Detached HEAD: give the branch name as the argument"
fi

# Disable rebase for git pull, so it does not try to rebase the branch onto its upstream when it is reset to it.
git config pull.rebase false

remote=$(git config --get "branch.$branch.remote" || echo origin)
git fetch --quiet "$remote"
upstream=$(git rev-parse --symbolic-full-name "$branch@{upstream}" 2> /dev/null || echo "refs/remotes/$remote/$branch")
git rev-parse --verify --quiet "$upstream^{commit}" > /dev/null || die "No upstream $upstream"
old=$upstream
backup=
if git rev-parse --verify --quiet "refs/heads/$branch" > /dev/null; then
    old=refs/heads/$branch
    if ! git merge-base --is-ancestor "$old" "$upstream"; then
        rc=0
        git merge-base "$old" "$upstream" > /dev/null || rc=$?
        [[ $rc -eq 1 ]] || die "$branch has commits that $upstream lacks: merge or rebase it yourself"
        # A shallow clone may just lack the commits both share.
        [[ $(git rev-parse --is-shallow-repository) == false ]] ||
            die "$branch shares no commit with $upstream in a shallow clone: run git fetch --unshallow and retry"
        backup=backup/$branch-$(date +%Y%m%d-%H%M%S)
    fi
fi
git symbolic-ref --quiet HEAD > /dev/null ||
    [[ -n $(git for-each-ref --count=1 --contains HEAD refs/heads refs/remotes refs/tags) ]] ||
    die "The detached HEAD has commits no branch or tag has: put them on a branch first"
git diff --cached --quiet --ignore-submodules HEAD -- || die "Staged changes: commit or stash them first"
# git submodule update would leave behind what a submodule has checked out on no branch or tag of its own.
# shellcheck disable=SC2016 # expanded by git submodule foreach
orphaned=$(git submodule foreach --quiet --recursive '[ "$(git rev-parse HEAD)" = "$sha1" ] ||
    [ -n "$(git for-each-ref --count=1 --contains HEAD refs/heads refs/remotes refs/tags)" ] || echo "$displaypath"')
[[ -z $orphaned ]] || die "Submodule $orphaned has commits no branch or tag has: put them on a branch first"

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

if [[ -n $backup ]]; then
    git branch "$backup" "$old"
    log "$upstream got rewritten, $branch is reset to it, the old one kept as $backup"
fi
git checkout --no-recurse-submodules "${force[@]}" -B "$branch" "$upstream"
[[ ${#leftovers[@]} -eq 0 ]] || rm -f -- "${leftovers[@]}"
git submodule update --init --recursive
git status --short --branch
