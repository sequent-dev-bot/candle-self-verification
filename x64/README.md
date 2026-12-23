# Candle x64 soundness certificate

The recorded certificate contains the proof dependencies of
`x64BootstrapProof$candle_top_level_soundness`. The traced CakeML build,
conversion and merge completed at the CakeML and HOL revisions of
[regression job 3787](https://cakeml.org/regression.cgi/job/3787).
Full Candle replay and the final exact checks remain unverified for this
certificate.

## Replay a certificate

Use Linux x86-64 or ARM64 with the [repository prerequisites](../README.md#setup),
`jq`, `zstd` and GNU `time`. Use a fresh build directory and a workspace path
without spaces or shell metacharacters. Replay needs the locally held
`selected.pft.zst`, `cake.S` and `config_enc_str.txt` from the same traced build.
If you need to generate them, see [Regenerate the certificate](#regenerate-the-certificate).

The theorem constrains the starting machine state, including the x64 code,
data and configuration. The [job 3787 bootstrap archive](https://cakeml.org/regression/artefacts/3787/cake-x64.tar.gz)
provides support files such as the Makefile and FFI. The archive's own assembly
and configuration both differ from the traced build's files, even at identical
CakeML and HOL revisions. Use the pair that accompanies the PFT.

Run these commands from the repository root in Bash. They clone the pinned
Candle source for either replay path.

```bash
repo=$PWD
pin() { jq -ser "add | .$1" "$repo/pins.json" "$repo/x64/pins.json"; }
work="$repo/build/x64"
mkdir -p "$work"
(
  set -euo pipefail
  git clone https://github.com/CakeML/candle.git "$work/candle"
  git -C "$work/candle" checkout --detach "$(pin candle)"
)
```

On ARM64, set `QEMU` to the absolute path of `qemu-x86_64-static` before
building. The script verifies the support archive, installs the capture's
assembly and config, patches the FFI, and builds an x64 executable with
Candle's code and data buffer sizes. It generates `insulate.ml` and
`candle_boot.cml` using the pinned Candle parser and REPL glue. Candle starts
from `candle/build` to load the configuration and boot files there.

```bash
archive_dir=/absolute/path/to/certificate
(
  set -euo pipefail
  mkdir -p "$work/replay"
  cd "$work/replay"
  cp -- "$archive_dir"/{selected.pft.zst,cake.S,config_enc_str.txt} .
  cp -- "$repo"/x64/expected-{axioms,target}.pft .
  grep '  selected[.]pft[.]zst$' "$repo/x64/SHA256SUMS" | sha256sum --strict -c -
  zstd -d selected.pft.zst -o selected.pft
  grep -v '  selected[.]pft[.]zst$' "$repo/x64/SHA256SUMS" | sha256sum --strict -c -
  "$repo/build-candle.sh" "$work/candle" "$PWD"
  CML_HEAP_SIZE=100000 CML_STACK_SIZE=1024 \
    "$repo/x64/replay.sh" "$work/candle" "$PWD"
)
```

The runtime settings in the example are in MiB. Allow ample memory and disk
space. A previous full replay at those settings reached the heap limit using
an older certificate and Candle executable. For the current certificate the
compressed and unpacked PFTs use 5,331,279,784 and 24,469,750,749 bytes,
respectively. The helper keeps the patched reader, extracted PFT footers and
`replay.log` in the replay directory.

Successful replay ends with `X64_CERTIFICATE_VERIFIED` after three file
completions and four `CHECKED` lines. Candle checks the exact hypotheses and
conclusion of the target and the statements of `SELECT_AX`, `ETA_AX` and
`INFINITY_AX`. The two check files contain terms and `LOAD`/`EXPECT`
instructions. They come from HOL's serialized theory exports independently
of proof conversion and merging. They share the Candle vocabulary mapping
and PFT writer with the conversion path.

## Regenerate the certificate

Use the shared toolchain in [the root pins](../pins.json) and the CakeML and
holbuild revisions in [the x64 pins](pins.json). Use the `repo`, `pin` and
`work` settings from the replay setup above. A fresh serial tracing build
took 30 h 40 min. The recorded target-only merge took 5 h 3 min and peaked
at about 112 GiB RSS.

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
  "$repo/build-poly.sh" "$work/polyml"
  git clone --filter=blob:none https://github.com/HOL-Theorem-Prover/holbuild.git "$work/holbuild"
  git -C "$work/holbuild" checkout --detach "$(pin holbuild)"
  git -C "$work/holbuild" apply "$repo/x64/holbuild-gc.patch"
  make -C "$work/holbuild" POLY="$HOLBUILD_POLY" POLYC="$HOLBUILD_POLYC" \
    PREFIX="$work/holbuild-install" install
)
```

The Poly/ML pin is based on `rc-5.9.3` and includes
[`exportSmall`](https://github.com/polyml/polyml/pull/349) and a
[GC sharing fix](https://github.com/polyml/polyml/pull/291). The holbuild
patch enables sharing and passes 16 GC threads at the 64,000 MB heap cap
used on the capture machine.

### Capture the traces

```bash
cake="$work/cakeml"
(
  set -euo pipefail
  git clone --filter=blob:none https://github.com/CakeML/cakeml.git "$cake"
  git -C "$cake" checkout --detach "$(pin cakeml)"
  git -C "$cake" apply "$repo/x64/cakeml-holbuild.patch"

  cd "$cake"
  "$builder" -j8 buildhol --trknl > "$work/buildhol.log" 2>&1
  hol=$(tail -n 1 "$work/buildhol.log")
  actual_hol=$(git -C "$hol" rev-parse HEAD)
  test "$actual_hol" = "$(pin producer_hol)"
  /usr/bin/time -v "$builder" -j1 --max-heap 64000 build --trknl \
    --skip-checkpoints --skip-proof-steps x64BootstrapProofTheory > "$work/capture.log" 2>&1
  test -s compiler/bootstrap/compilation/x64/cake.S
  test -s compiler/bootstrap/compilation/x64/config_enc_str.txt
)
```

The manifest patch selects the capture's HOL revision and removes timeout
entries for the deleted `source_evalProofScript.sml` and
`lab_filterProofScript.sml`. Keep the `.tr.gz` and `.dat` files for each theory
in HOL's and CakeML's build trees. Keep both outputs of `x64BootstrapTheory`
in `compiler/bootstrap/compilation/x64` with that capture. Fresh builds can
embed different build information, so the recorded archive hashes apply
only to the recorded build.

### Convert and merge the single root

The conversion script follows theory dependencies and writes
`candle.order` with the logical preamble, per-theory PFTs and the compute
preamble after `cv`. It reads the target sequent and axiom terms from the
`.dat` files. If you already have `candle.order`, both check files and all of
the ordered PFT inputs, you can skip conversion. Decompress any packed
per-theory inputs and make sure the paths in `candle.order` point to the
uncompressed files. To change the merge options, start with those ordered
inputs. The merged `selected.pft` has already reused local IDs.

The merge uses a 106,000 MB Poly/ML heap cap, GC sharing and 16 GC threads.
The `PFT_HOL` wrapper passes these runtime flags before `hol run`.

```bash
(
  set -euo pipefail
  hol=$(tail -n 1 "$work/buildhol.log")
  actual_hol=$(git -C "$hol" rev-parse HEAD)
  test "$actual_hol" = "$(pin converter_hol)"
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
    --save-defs --output selected.pft.partial > merge.log 2>&1
  mv selected.pft.partial selected.pft
)
```

`--save-defs` saves each reachable definition result as a named theorem
alongside the target. Names have the form `def:<merged theorem ID>` and can
vary across merges. The audit retains these theorems and rejects duplicate
saves, other names and definition names whose IDs differ from the SAVE
operand. Its independent statement comparisons cover the target and the
three axioms. The recorded archive predates the use of `--save-defs` and
still works with the same audit.

### Replay with the regenerated executable

Use the assembly and config from the capture that produced your ordered
PFTs. Check the regenerated EXPECT inputs against the checked-in references
before replay.

```bash
(
  set -euo pipefail
  cd "$work/regenerated"
  cmp expected-axioms.pft "$repo/x64/expected-axioms.pft"
  cmp expected-target.pft "$repo/x64/expected-target.pft"
  "$repo/build-candle.sh" "$work/candle" "$cake/compiler/bootstrap/compilation/x64"
  CML_HEAP_SIZE=100000 CML_STACK_SIZE=1024 \
    "$repo/x64/replay.sh" "$work/candle" "$PWD"
)
```
