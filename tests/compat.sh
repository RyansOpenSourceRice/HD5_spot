#!/bin/sh
# Copyright 2026 Ryan
# SPDX-License-Identifier: Apache-2.0
#
# Differential compat oracle (v0.7.0): compare HD5_spot against the
# reference HDF5 stack (h5py/libhdf5 + hdf5-tools) on identical
# multi-dataset nested-group trees. Producers: Ada write_multi, C
# hd5_write_multi_file, h5py (libver='earliest'). Consumers: our
# read_dataset/list_group, h5dump/h5ls, h5py. Every dataset must be
# byte-identical across all three producers and all three readers.
# Needs: h5dump h5ls alr gprbuild gcc-able toolchain, python3+h5py.
# Skips gracefully (exit 0) when the HDF5 tools are absent.

set -u

fail=0
pass=0

ok() {
  pass=$((pass + 1))
  echo "ok   $1"
}

no() {
  fail=$((fail + 1))
  echo "FAIL $1"
}

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "skip: $1 not installed, compat needs HDF5 tools"
    exit 0
  fi
}

need h5dump
need h5ls

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

cd "$ROOT" || exit 1
alr -n build >/dev/null || { echo "FAIL alr build"; exit 1; }
alr exec -- gprbuild -P examples/examples.gpr >/dev/null || {
  echo "FAIL examples build"
  exit 1
}
alr exec -- gprbuild -P tests/c_smoke.gpr >/dev/null || {
  echo "FAIL c_smoke build"
  exit 1
}

echo "compat versions:"
echo "  hd5_spot: $(grep '^version' alire.toml | head -1)"
echo "  hdf5-tools: $(h5ls -V 2>&1 | head -1)"
if command -v python3 >/dev/null 2>&1; then
  echo "  h5py:     $(python3 -c 'import h5py; print(h5py.version.version, h5py.version.hdf5_version)' 2>/dev/null || echo absent)"
else
  echo "skip: python3 absent, compat needs h5py as reference library"
  exit 0
fi
need python3
python3 -c "import h5py" 2>/dev/null || {
  echo "skip: h5py absent, compat needs reference library"
  exit 0
}

# ---- producers: same logical tree from three libraries ----
"$BIN/write_multi" "$TMP/ada.h5" || { echo "FAIL ada producer"; exit 1; }
"$BIN/e2e_c_write_multi" "$TMP/c.h5" || { echo "FAIL c producer"; exit 1; }
cat > "$TMP/mkref.py" <<PY
import h5py
import numpy as np
with h5py.File("$TMP/ref.h5", 'w', libver='earliest') as f:
    f.create_dataset('dset_i32', (4,6), dtype='<i4',
                     data=np.arange(1,25, dtype='<i4').reshape(4,6))
    g = f.create_group('grp')
    g.create_dataset('gdata', (4,6), dtype='<i4',
                     data=np.arange(25,49, dtype='<i4').reshape(4,6))
    s = g.create_group('sub')
    s.create_dataset('fdata', (8,), dtype='<f8',
                     data=np.array([0.5,1.0,1.5,2.0,2.5,3.0,3.5,4.0]))
PY
python3 "$TMP/mkref.py" || { echo "FAIL h5py producer"; exit 1; }

# ---- 1. deterministic planner: Ada and C files byte-identical ----
if cmp -s "$TMP/ada.h5" "$TMP/c.h5"; then
  ok "ada/c producers identical"
else
  no "ada/c producers identical"
fi

# ---- 2. same tree in h5ls across all three producers ----
h5ls -r "$TMP/ada.h5" > "$TMP/ls_ada.txt" 2>/dev/null
h5ls -r "$TMP/ref.h5" > "$TMP/ls_ref.txt" 2>/dev/null
h5ls -r "$TMP/c.h5" > "$TMP/ls_c.txt" 2>/dev/null
if cmp -s "$TMP/ls_ada.txt" "$TMP/ls_ref.txt" &&
   cmp -s "$TMP/ls_c.txt" "$TMP/ls_ref.txt"; then
  ok "h5ls tree matches reference"
else
  no "h5ls tree matches reference"
fi

# ---- 3. byte matrix: each dataset x each producer x each reader ----
cat > "$TMP/h5read.py" <<PYEOF2
import h5py, sys
f = h5py.File(sys.argv[1], 'r')
o = f
for c in sys.argv[2].strip('/').split('/'):
    o = o[c]
sys.stdout.buffer.write(o[...].tobytes())
PYEOF2
for D in /dset_i32 /grp/gdata /grp/sub/fdata; do
  for P in ada c ref; do
    "$BIN/read_dataset" "$TMP/$P.h5" "$D" > "$TMP/got.bin" 2>/dev/null || {
      no "our read $D on $P runs"
      continue
    }
    h5dump -d "$D" -o "$TMP/exp.bin" -b "$TMP/$P.h5" >/dev/null 2>&1
    if cmp -s "$TMP/got.bin" "$TMP/exp.bin"; then
      ok "our/h5dump agree $D on $P"
    else
      no "our/h5dump agree $D on $P"
    fi
    python3 "$TMP/h5read.py" "$TMP/$P.h5" "$D" > "$TMP/want.bin" 2>/dev/null || {
      no "h5py read $D on $P runs"
      continue
    }
    if cmp -s "$TMP/got.bin" "$TMP/want.bin"; then
      ok "our/h5py agree $D on $P"
    else
      no "our/h5py agree $D on $P"
    fi
  done
done

echo "compat: $pass passed, $fail failed"
exit "$fail"
