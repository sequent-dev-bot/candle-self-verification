#!/usr/bin/env bash
# Build an x64 Candle runtime. On ARM64, cross-compile with Zig and run it
# under QEMU. A capture directory supplies the exact assembly and config.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: $0 /path/to/Candle [/path/to/x64-outputs]" >&2
  exit 2
fi
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
pin() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$root/pins.json" "$1"; }
capture=
if [[ $# -eq 2 ]]; then
  if [[ ! -d "$2" ]]; then
    echo "expected an existing capture directory: $2" >&2
    exit 2
  fi
  capture=$(realpath -- "$2")
fi
CDPATH= cd -- "$1"
mkdir -p candle/build
CDPATH= cd -- candle/build
rm -f -- cake cake.x86 cake.o basis_ffi.o

curl -fL -o cake-x64.tar.gz \
  "https://cakeml.org/regression/artefacts/$(pin cakeml_bootstrap_job)/cake-x64.tar.gz"
printf '%s  cake-x64.tar.gz\n' "$(pin cakeml_bootstrap_archive_sha256)" | sha256sum --strict -c -
tar xzf cake-x64.tar.gz --strip-components=1
if [[ -n "$capture" ]]; then
  cp -- "$capture/cake.S" "$capture/config_enc_str.txt" .
fi
patch basis_ffi.c ../basis_ffi.c.patch

data_buffer=-DDATA_BUFFER_SIZE=655360000
code_buffer=-DCODE_BUFFER_SIZE=524288000
case "$(uname -m)" in
  x86_64)
    CFLAGS="${CFLAGS:-} $data_buffer $code_buffer" make cake ;;
  aarch64|arm64)
    if [[ "${QEMU:-}" != /* || ! -x "$QEMU" ]]; then
      echo "set QEMU to the absolute path of qemu-x86_64-static" >&2
      exit 2
    fi
    cc=(python-zig cc -target x86_64-linux-musl -static)
    "${cc[@]}" -O2 -DEVAL "$code_buffer" -c cake.S -o cake.o
    "${cc[@]}" -O2 -DEVAL "$data_buffer" -include sys/time.h -c basis_ffi.c -o basis_ffi.o
    "${cc[@]}" cake.o basis_ffi.o -o cake.x86 -lm
    printf '#!/usr/bin/env bash\nexec %q "$(dirname "$0")/cake.x86" "$@"\n' "$QEMU" > cake
    chmod +x cake ;;
  *)
    echo "this recipe needs x86-64 or ARM64 Linux, not $(uname -m)" >&2
    exit 1 ;;
esac
./cake --types < /dev/null > types.txt 2>&1
python3 ../insulate.py types.txt insulate.ml
python3 ../boot/prepend_parser.py ../boot/repl_glue.cml candle_boot.cml
echo "Candle runtime built in $PWD"
