#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  make-help.sh [makefile ...]

Prints "target  description" for every Makefile target documented with a
"## " comment (e.g. "build: ## Build the thing"), sorted by target name and
word-wrapped to the terminal width (COLUMNS, when set, overrides the width
of the terminal). Intended to be called from a Makefile's help target
instead of inlining the parsing logic there, e.g.:

  help: ## Show available targets
  	@bash ./scripts/unix/make-help.sh $(MAKEFILE_LIST)

If no makefile is given, "Makefile" in the current directory is used.
EOF
}

[[ "${1:-}" != "-h" && "${1:-}" != "--help" ]] || {
    usage
    exit 0
}

FILES=("$@")
[[ ${#FILES[@]} -gt 0 ]] || FILES=("Makefile")

NAME_W=30
COLS=${COLUMNS:-$(tput cols 2>/dev/null || echo 100)}
# The name and the space after it take NAME_W + 1 columns of every line.
WRAP_W=$(( COLS - NAME_W - 1 > 40 ? COLS - NAME_W - 1 : 40 ))

echo "Available commands in sorted order:"

# Sorted by the target name alone, byte by byte: the order depends neither on
# the locale nor on what follows the name in the makefile.
grep -h -E '^[a-zA-Z0-9_-]+:.*## ' "${FILES[@]}" | \
    awk -F ':.*## ' -v OFS=$'\x01' '{print $1, $2}' | \
    LC_ALL=C sort -s -t $'\x01' -k 1,1 | \
    while IFS=$'\x01' read -r name desc; do
        printf "%-${NAME_W}s " "$name"
        echo "$desc" | fold -s -w "$WRAP_W" | sed 's/[[:space:]]*$//' | \
            awk -v pad="$NAME_W" 'NR==1{print;next}{printf "%*s%s\n", pad+1, "", $0}'
    done
