#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
  echo "usage: $0 HOL CAKEML ARTIFACT_DIR ['Theory\$theorem']" >&2
  exit 2
fi
recipe=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
hol=$(CDPATH= cd -- "$1" && pwd -P)
cakeml=$(CDPATH= cd -- "$2" && pwd -P)
target=${4:-'x64BootstrapProof$candle_top_level_soundness'}
pft="$hol/src/postkernel/prooftrace/pft.sh"
export HOL_PFT_LIB_DIR=$(dirname -- "$pft")

mkdir -p "$3"
CDPATH= cd -- "$3"
{
  find "$hol/src" -type f -name '*Theory.tr.gz' -print
  find "$cakeml/.holbuild/obj" "$cakeml/.holbuild/packages/"*/obj \
    -type d -name .hol -prune -o -type f -name '*Theory.tr.gz' -print
} | sort > trace-paths.txt
TRACE_ROOT_THEORY=${target%%\$*} "$hol/bin/hol" run --bare "$recipe/source-order.sml"
TRACE_EXPECTED_TARGET=$target "$hol/bin/hol" run --bare "$recipe/expected-target.sml" \
  > expected-target.log 2>&1
grep -Fx TARGET_EXPECTED_COMPLETE expected-target.log

mkdir -p theories emit
"$pft" preamble --output preamble.pft
"$pft" compute-preamble --output compute-preamble.pft
printf '%s\n' preamble.pft > candle.order
while IFS=$'\t' read -r theory trace; do
  output="theories/$theory.pft"
  printf 'EMIT %s\n' "$theory"
  "$pft" emit --ruleset candle --trace "$trace" --output "$output" \
    > "emit/$theory.log" 2>&1
  printf '%s\n' "$output" >> candle.order
  if [[ $theory == cv ]]; then
    printf '%s\n' compute-preamble.pft >> candle.order
  fi
done < raw-order.txt
