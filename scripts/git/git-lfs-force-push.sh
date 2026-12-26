#!/usr/bin/env bash
# Pushes to Azure DevOps in two steps: LFS objects first (retried, already uploaded files are skipped),
# then the branch itself. Always over HTTP/1.1, see .gitconfig for why.
# Refuses to start if the pushed history contains an LFS object bigger than SPLIT_SIZE, e.g. a file
# that was committed whole and split only in a later commit.
#
# Usage: scripts/git/git-lfs-force-push.sh [<remote>] [<branch> | <src>:<dst>]
#   scripts/git/git-lfs-force-push.sh                          current branch to origin
#   scripts/git/git-lfs-force-push.sh origin HEAD:feature/foo  current commit to a new branch, for a pull request
#   RETRIES=10 RETRY_DELAY=60 scripts/git/git-lfs-force-push.sh
set -euo pipefail

SPLIT_SIZE=${SPLIT_SIZE:-1G}
RETRIES=${RETRIES:-5}
RETRY_DELAY=${RETRY_DELAY:-30}
git=(git -c http.version=HTTP/1.1)

remote=${1:-origin}
refspec=${2:-HEAD}
src=${refspec%%:*}
if [[ $refspec == *:* ]]; then
    dst=${refspec#*:}
    [[ $dst == refs/* ]] || dst=refs/heads/$dst
else
    dst=$(git rev-parse --symbolic-full-name "$src")
fi
git rev-parse --verify --quiet "$src^{commit}" >/dev/null || { echo "error: '$src' is not a commit" >&2; exit 1; }
[[ $dst == refs/heads/* ]] || { echo "error: can't tell the target branch, use <src>:<dst>" >&2; exit 1; }
branch=${dst#refs/heads/}
log=$(mktemp)
trap 'rm -f "$log"' EXIT

# 1. Nothing oversized anywhere in the commits that are not on the remote yet.
"${git[@]}" lfs push --dry-run "$remote" "$src" >"$log" 2>/dev/null ||
    { echo "error: 'git lfs push --dry-run $remote $src' failed" >&2; exit 1; }
limit=$(numfmt --from=iec "$SPLIT_SIZE")
media=$(git lfs env 2>/dev/null | sed -n 's/^LocalMediaDir=//p')
# --dry-run lists every empty file, LFS-tracked or not, as the object of no content, which git-lfs
# neither stores nor uploads.
empty_oid=$(sha256sum </dev/null | cut -d' ' -f1)
big=() missing=() count=0 total=0
while read -r _ oid _ path; do
    [[ $oid == "$empty_oid" ]] && continue
    obj=$media/${oid:0:2}/${oid:2:2}/$oid
    [[ -f $obj ]] || { missing+=("$path"); continue; }
    size=$(stat -c %s "$obj")
    count=$((count + 1)) total=$((total + size))
    ((size > limit)) && big+=("$(numfmt --to=iec "$size")  $path")
done <"$log"

if ((${#big[@]})); then
    echo "error: the pushed history contains LFS objects bigger than $SPLIT_SIZE:" >&2
    printf '  %s\n' "${big[@]}" >&2
    echo "They would stay on the server for good, even if a later commit splits them." >&2
    echo "Take them out of the unpushed commits first (e.g. git reset --soft $remote/<branch> and commit again)." >&2
    exit 1
fi
if ((${#missing[@]})); then
    echo "error: LFS content missing locally, run 'git lfs fetch' first:" >&2
    printf '  %s\n' "${missing[@]}" >&2
    exit 1
fi

# 2. LFS objects. A failed attempt keeps what it uploaded, so each retry only sends the rest.
echo "LFS: $count file(s), $(numfmt --to=iec "$total") to upload to $remote (files already there are skipped)"
for ((i = 1; ; i++)); do
    "${git[@]}" lfs push "$remote" "$src" && break
    ((i < RETRIES)) || { echo "error: LFS upload failed $RETRIES times" >&2; exit 1; }
    echo "LFS upload failed (attempt $i/$RETRIES), retrying in ${RETRY_DELAY}s..." >&2
    sleep "$RETRY_DELAY"
done

# 3. The branch. Only commits and LFS pointers are left, so this is quick.
status=0
"${git[@]}" push "$remote" "$src:$dst" 2>&1 | tee "$log" || status=$?
if ((status)); then
    if grep -q TF402455 "$log"; then
        echo >&2
        echo "'$branch' only accepts pull requests. The LFS files are uploaded already, so push to a new branch:" >&2
        echo "  $0 $remote $src:feature/<name>" >&2
    fi
    exit 1
fi

echo "Done:"
echo "Branch: $branch"
