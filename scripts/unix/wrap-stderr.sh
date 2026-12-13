#!/usr/bin/env bash
set -euo pipefail

STDERR_LOG="$(mktemp)"
trap 'rm -f "$STDERR_LOG"' EXIT

set +e
{ "$@" 2>&1 1>&3 3>&- | tee -a "$STDERR_LOG"; } 3>&1
EXIT_CODE=${PIPESTATUS[0]}
set -e

if (( EXIT_CODE != 0 )); then
  {
    echo "Command failed with exit code $EXIT_CODE"
    echo "--- Last stderr lines ---"
    tail -n "${TAIL_N:-200}" "$STDERR_LOG" || true
  } >&2
fi

exit "$EXIT_CODE"
