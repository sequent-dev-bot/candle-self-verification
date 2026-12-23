#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "usage: $0 CANDLE ARTIFACT_DIR ['Theory\$theorem']" >&2
  exit 2
fi
recipe=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
candle=$(CDPATH= cd -- "$1" && pwd -P)
artifacts=$(CDPATH= cd -- "$2" && pwd -P)
target=${3:-'x64BootstrapProof$candle_top_level_soundness'}
# Candle inserts the trace path into the footer extractor's shell command.
case "$artifacts" in
  *[!A-Za-z0-9._/+-]*) echo "unsupported replay path: $artifacts" >&2; exit 2 ;;
esac
if [[ ! $target =~ ^[A-Za-z0-9_]+\$[A-Za-z0-9_]+$ ]]; then
  echo "expected a qualified theorem name: $target" >&2
  exit 2
fi

patch -s "$candle/candle/pft/replay.ml" "$recipe/candle-audit.patch" \
  -o "$artifacts/replay-patched.ml"
sed "s|^let here = .*|let here = \"$artifacts/\";;|" \
  "$artifacts/replay-patched.ml" > "$artifacts/replay.ml"
printf 'let _ = check_certificate "%s";;\n' "$target" >> "$artifacts/replay.ml"

export CML_HEAP_SIZE=${CML_HEAP_SIZE:-100000} CML_STACK_SIZE=${CML_STACK_SIZE:-1024}
log="$artifacts/replay.log"
if ! printf '#use "%s";;\n' "$artifacts/replay.ml" | \
    /usr/bin/time -v "$candle/candle.sh" > "$log" 2>&1; then
  echo "Candle exited unsuccessfully. See $log." >&2
  exit 1
fi
if [[ $(grep -Fxc 'Success!' "$log") -ne 3 ]] ||
    [[ $(grep -Fxc 'X64_CERTIFICATE_VERIFIED' "$log") -ne 1 ]] ||
    grep -Eq 'EXCEPTION:|ERROR:|Parsing failed' "$log"; then
  echo "Certificate checks failed. See $log." >&2
  exit 1
fi
echo "X64_CERTIFICATE_VERIFIED ($log)"
