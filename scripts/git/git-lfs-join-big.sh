#!/usr/bin/env bash
# Rebuilds files split by scripts/git/git-lfs-split-big.sh from <file>.part-NN and checks them against <file>.sha256.
# Supposed to run automatically after checkout/merge when hooks are enabled (git config core.hooksPath .githooks).
#
# Usage: scripts/git/git-lfs-join-big.sh [--verify]
#   --verify  re-hash files that already exist instead of trusting their size
set -euo pipefail

verify=0
[[ ${1:-} == --verify ]] && verify=1
cd "$(git rev-parse --show-toplevel)"

status=0
while IFS= read -r -d '' first; do
    base=${first%.part-00}
    sum=$base.sha256
    parts=("$base".part-[0-9][0-9])

    [[ -f $first ]] || continue
    [[ -f $sum ]] || { echo "skip: $base (no $sum)" >&2; status=1; continue; }

    if head -c 100 "$first" | grep -q '^version https://git-lfs'; then
        echo "skip: $base (parts are LFS pointers - run 'git lfs pull' first)" >&2
        status=1
        continue
    fi

    expected_size=$(stat -c %s "${parts[@]}" | awk '{s += $1} END {print s}')
    expected_hash=$(cut -d' ' -f1 "$sum")

    if [[ -f $base ]] && (($(stat -c %s "$base") == expected_size)); then
        ((verify)) || continue
        [[ $(sha256sum < "$base" | cut -d' ' -f1) == "$expected_hash" ]] && { echo "ok: $base"; continue; }
    fi

    echo "joining: $base (${#parts[@]} parts)"
    cat "${parts[@]}" > "$base.joining"
    if [[ $(sha256sum < "$base.joining" | cut -d' ' -f1) != "$expected_hash" ]]; then
        rm -f "$base.joining"
        echo "error: $base checksum mismatch - parts are incomplete or corrupt" >&2
        status=1
        continue
    fi
    chmod --reference="$first" "$base.joining"
    mv -f "$base.joining" "$base"
done < <(git ls-files -z -- '*.part-00')

exit $status
