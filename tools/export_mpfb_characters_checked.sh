#!/bin/zsh
# Fail-closed Blender wrapper. Blender can otherwise print a Python traceback
# and still exit zero, causing an incomplete character batch to look successful.
set -u
set -o pipefail

ROOT="${0:A:h:h}"
BLENDER_BIN="${BLENDER_BIN:-/Applications/Blender.app/Contents/MacOS/Blender}"
LOG_PATH="$(mktemp -t aldoria-character-export.XXXXXX)"
trap 'rm -f "$LOG_PATH"' EXIT

set +e
"$BLENDER_BIN" --background --python-exit-code 1 \
  --python "$ROOT/tools/export_mpfb_characters.py" -- "$@" 2>&1 | tee "$LOG_PATH"
blender_status=${pipestatus[1]}
set -e

if (( blender_status != 0 )); then
  print -u2 "MPFB_BATCH_WRAPPER_FAIL blender_exit=$blender_status"
  exit "$blender_status"
fi
if command grep -q '^Traceback (most recent call last):' "$LOG_PATH"; then
  print -u2 "MPFB_BATCH_WRAPPER_FAIL traceback_with_zero_exit"
  exit 91
fi
if ! command grep -q '^MPFB_BATCH_COMPLETE ' "$LOG_PATH"; then
  print -u2 "MPFB_BATCH_WRAPPER_FAIL missing_completion_sentinel"
  exit 92
fi
print "MPFB_BATCH_WRAPPER_PASS"
