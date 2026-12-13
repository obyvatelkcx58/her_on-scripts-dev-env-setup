#!/usr/bin/env bash
# Splits files bigger than SPLIT_SIZE into <file>.part-NN (LFS) + <file>.sha256 (plain git),
# ignores the original and stages the result. scripts/git/git-lfs-join-big.sh rebuilds the original.
#
# Usage: scripts/git/git-lfs-split-big.sh [file...]
#   no args  -> every non-ignored file in the repo bigger than SPLIT_SIZE
#   SPLIT_SIZE=500M scripts/git/git-lfs-split-big.sh zynq/foo.run
set -euo pipefail

SPLIT_SIZE=${SPLIT_SIZE:-1G}
limit=$(numfmt --from=iec "$SPLIT_SIZE")
root=$(git rev-parse --show-toplevel)

files=()
if (($#)); then
    for f in "$@"; do files+=("$(realpath --relative-to="$root" "$f")"); done
    cd "$root"
else
    cd "$root"
    while IFS= read -r -d '' f; do
        [[ -f $f && ! -L $f && $f != *.part-[0-9][0-9] ]] || continue
        (($(stat -c %s "$f") > limit)) && files+=("$f")
    done < <(git ls-files -z --cached --others --exclude-standard | sort -zu)
fi

((${#files[@]})) || { echo "Nothing bigger than $SPLIT_SIZE."; exit 0; }

for f in "${files[@]}"; do
    [[ -f $f ]] || { echo "skip: $f (not a file)" >&2; continue; }
    dir=$(dirname "$f") name=$(basename "$f")

    if [[ -f $f.sha256 && -f $f.part-00 ]] && (cd "$dir" && sha256sum -c --status "$name.sha256"); then
        echo "up to date: $f"
        continue
    fi

    # Parts must land in LFS, never as multi-GB blobs in plain git.
    if [[ $(git check-attr filter -- "$f.part-00" | awk -F': ' '{print $3}') != lfs ]]; then
        echo "error: $f.part-NN is not LFS-tracked - check .gitattributes" >&2
        exit 1
    fi

    echo "splitting: $f ($(numfmt --to=iec "$(stat -c %s "$f")") -> $SPLIT_SIZE parts)"
    rm -f "$f".part-[0-9][0-9]
    split -b "$SPLIT_SIZE" -d -a 2 "$f" "$f.part-"
    chmod --reference="$f" "$f".part-[0-9][0-9]   # keeps the exec bit of installers
    (cd "$dir" && sha256sum "$name") > "$f.sha256"

    # shellcheck disable=SC2001 # ${f//pattern/\\&} would need bash 5.2+
    entry="/$(sed 's/[][*?\\]/\\&/g' <<<"$f")"
    grep -qxF -- "$entry" .gitignore 2>/dev/null || echo "$entry" >> .gitignore

    git rm --cached --quiet --ignore-unmatch -- "$f"
    git add -- "$f".part-[0-9][0-9] "$f.sha256" .gitignore
done

echo "Done. Review with 'git status' and commit."
