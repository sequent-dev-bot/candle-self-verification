# Candle x64 soundness certificate

The certificate contains the proof dependencies of the single exported theorem
`x64BootstrapProof$candle_top_level_soundness`. The traced CakeML build,
conversion and merge completed. Candle ran out of heap during replay, before
the final axiom and theorem checks.

## Replay a certificate

Use a fresh Linux x86-64 or ARM64 setup with the [repository prerequisites](../README.md#setup),
`jq` and GNU `time`. Use a workspace path without spaces or shell metacharacters.
Replay uses Candle alone. The x64 binary and its boot files come from the pinned
[CakeML bootstrap archive](https://cakeml.org/regression/artefacts/3682/cake-x64.tar.gz).

From the repository root:

```bash
repo=$PWD
pins="$repo/x64/pins.json"
pin() { jq -er ".$1" "$pins"; }
work="$repo/build/x64"
mkdir -p "$work/replay"
(
  set -e
  git clone https://github.com/CakeML/candle.git "$work/candle"
  git -C "$work/candle" checkout --detach "$(pin candle)"
  "$repo/build-candle.sh" "$work/candle" "$pins"
)
```

On ARM64, set `QEMU` to the absolute path
to `qemu-x86_64-static` before running `build-candle.sh`. The build extracts
`config_enc_str.txt`, `candle_boot.cml`, `candle_boot.ml` and `repl_boot.cml`
with the compiler, generates `insulate.ml`, and appends the change to the
Candle root directory to `candle_boot.ml`. Keep all of these in
`candle/build` when reusing an existing binary.

Public hosting for `selected.pft.zst` is pending. The compressed file is
5,527,001,130 bytes. If you have the archive, put it in `$work/replay` and
run the block below with `zstd` installed. You can also
[generate the certificate from source](#regenerate-the-certificate).

```bash
(
  set -euo pipefail
  cd "$work/replay"
  cp "$repo"/x64/expected-*.pft .
  grep '  selected[.]pft[.]zst$' "$repo/x64/SHA256SUMS" | sha256sum -c -
  zstd -d selected.pft.zst -o selected.pft
  sha256sum -c "$repo/x64/SHA256SUMS"
  CML_HEAP_SIZE=100000 CML_STACK_SIZE=1024 \
    "$repo/x64/replay.sh" "$work/candle" "$work/replay"
)
```

The two runtime settings are in MiB. Use a host or VM with at least the memory
and disk headroom of the recorded 128 GiB, 400 GiB environment. The unpacked
certificate alone uses 24,463,385,314 bytes. The helper applies
[`candle-audit.patch`](candle-audit.patch) to a copy of the pinned reader and
keeps it, the extracted PFT footers and `replay.log` in the artifact directory.

Successful replay ends with `X64_CERTIFICATE_VERIFIED` after three file
completions and four `CHECKED` lines. Candle must produce the exact hypotheses
and conclusion of the target theorem and account for `SELECT_AX`, `ETA_AX`
and `INFINITY_AX`. The two small check files contain terms and `LOAD`/`EXPECT`
instructions. They come from HOL's serialized theory exports, independently
of proof conversion and merging, and share the Candle vocabulary mapping and
PFT writer. They check the target sequent and axiom terms. The merge does not
export separate checks for the defining equations of the target's constants.

## Recorded replay failure

On an ARM64 VM under `qemu-x86_64-static`, Candle ran for 13 h 59 min with
the heap and stack settings above. It exited with status 1 and
`Program exited with nonzero exit code.` Peak RSS was 102,487,808 KiB
(97.7 GiB). The Linux cgroup recorded no additional OOM kill during replay.
With the same binary and a smaller heap, allocating an oversized array after
loading `candle/pft/pft.ml` reproduced the message and exit code. CakeML's
runtime semantics use exit 1 when GC cannot make room and exit 2 for stack
exhaustion. [CakeML stack semantics](https://github.com/CakeML/cakeml/blob/93fa4c5d4dbfdabc5976ae09fc3ae213fff86167/compiler/backend/semantics/stackSemScript.sml)

The full replay never completed the certificate or ran the exact
target and axiom comparisons or final counts. The audit helper above also
requires each expected sequent to be checked exactly once.

The last sampled file-descriptor position was 7,644,696,576. The reader
buffered its input. The preceding 4 KiB intersects 608 PFT instructions,
including ordinary inferences and deletion metadata, with zero `COMPUTE`
instructions. This bounds what the read sample describes. The exact instruction
being executed and the time spent in GC are unknown. The pinned reader
consumes deletion metadata without clearing the corresponding slots in its
type, term and theorem arrays.

## Regenerate the certificate

Run these commands from the same Bash session as setup. This path requires the
pinned Poly/ML, holbuild and CakeML sources in [`pins.json`](pins.json).
Use a fresh build directory. The recorded serial tracing build took 29 h 49 min.
The capped merge took 4 h 58 min and peaked at 118,602,280 KiB RSS.

### Build the tracing toolchain

```bash
export PATH="$work/polyml/bin:$PATH"
export LD_LIBRARY_PATH="$work/polyml/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export HOLBUILD_POLY="$work/polyml/bin/poly"
export HOLBUILD_POLYC="$work/polyml/bin/polyc"
export HOLBUILD_CACHE="$work/holbuild-cache"
export HOL_TRACE_MODE=export

builder="$work/holbuild-install/bin/holbuild"
(
  set -euo pipefail
  "$repo/build-poly.sh" "$work/polyml" "$pins"
  git clone --filter=blob:none https://github.com/HOL-Theorem-Prover/holbuild.git "$work/holbuild"
  git -C "$work/holbuild" checkout --detach "$(pin holbuild)"
  git -C "$work/holbuild" apply "$repo/x64/holbuild-gc.patch"
  make -C "$work/holbuild" POLY="$HOLBUILD_POLY" POLYC="$HOLBUILD_POLYC" \
    PREFIX="$work/holbuild-install" install
)
```

The Poly/ML pin is based on `rc-5.9.3` and includes the
[`exportSmall` changes](https://github.com/polyml/polyml/pull/349) and
[GC sharing fix](https://github.com/polyml/polyml/pull/291). The holbuild
patch enables sharing and passes 16 GC threads to HOL children at the
64,000 MB heap cap used for capture.

### Capture the traces

```bash
cake="$work/cakeml"
(
  set -euo pipefail
  git clone --filter=blob:none https://github.com/CakeML/cakeml.git "$cake"
  git -C "$cake" checkout --detach "$(pin cakeml)"
  revisions=$(pin 'cakeml_compat[]')
  mapfile -t compat <<< "$revisions"
  git -C "$cake" cherry-pick --no-commit "${compat[@]}"
  git -C "$cake" apply "$repo/x64/cakeml-holbuild.patch"

  cd "$cake"
  "$builder" -j8 buildhol --trknl > "$work/buildhol.log" 2>&1
  hol=$(tail -n 1 "$work/buildhol.log")
  test "$(git -C "$hol" rev-parse HEAD)" = "$(pin hol)"
  /usr/bin/time -v "$builder" -j1 --max-heap 64000 build --trknl x64BootstrapProofTheory \
    > "$work/capture.log" 2>&1
)
```

The three compatibility commits adjust CakeML to HOL's trace-flag API and
remove duplicate CV translations. The manifest patch sets the HOL pin and
drops a stale theory timeout. The traced build produces `.tr.gz` and
corresponding `.dat` files in HOL's and CakeML's build trees. Keep both
files for each theory.

### Convert and merge the single root

The conversion script follows parents from the theorem's theory to get dependency order.
It reads the exact target and canonical axiom terms from `.dat` into the two
`expected-*.pft` files. It also emits the logical preamble, 588 theory traces in
the recorded run, and the compute preamble after the `cv` theory. The resulting
`candle.order` lists the inputs to the merger.

The merger uses a separate 106,000 MB Poly/ML heap cap, with sharing enabled
and 16 GC threads. The earlier uncapped merge was killed by the Linux cgroup.
The successful run also passed `--debug gc --logfile` to record GC activity.
Set `PFT_HOL` to an executable wrapper outside the HOL checkout so that
`pft.sh` passes the runtime flags before `hol run`.

```bash
(
  set -euo pipefail
  hol=$(tail -n 1 "$work/buildhol.log")
  test "$(git -C "$hol" rev-parse HEAD)" = "$(pin hol)"
  "$hol/bin/Holmake" --poly_not_hol -j2 -C "$hol/src/postkernel/prooftrace" PFTCLI.uo
  "$repo/x64/convert.sh" "$hol" "$cake" "$work/regenerated"

  export PFT_MERGE_HOL="$hol/bin/hol"
  cat > "$work/hol-for-merge" <<'SH'
#!/bin/sh
exec "$PFT_MERGE_HOL" --maxheap 106000 --enablegcsharing --gcthreads=16 "$@"
SH
  chmod +x "$work/hol-for-merge"
  cd "$work/regenerated"
  PFT_HOL="$work/hol-for-merge" /usr/bin/time -v "$hol/src/postkernel/prooftrace/pft.sh" merge \
    --ruleset candle --order candle.order --target 'x64BootstrapProof$candle_top_level_soundness' \
    --output selected.pft.partial > merge.log 2>&1
  mv selected.pft.partial selected.pft
)
```

Replay the regenerated `selected.pft` and its two check files with
`"$repo/x64/replay.sh" "$work/candle" "$work/regenerated"`.
