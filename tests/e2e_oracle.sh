#!/bin/sh
# Copyright 2026 Ryan
# SPDX-License-Identifier: Apache-2.0
#
# End-to-end oracle for hd5_spot v0.4.0: build fixtures with h5import
# and h5py, then check list_group / read_dataset / list_attrs /
# read_attr against h5ls / h5dump.
# Needs: h5import h5dump h5ls alr gprbuild gcc-able toolchain,
#        python3 with h5py (attribute fixtures only).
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
    echo "skip: $1 not installed, oracle needs HDF5 tools"
    exit 0
  fi
}

need h5import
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

# ---- fixtures: contiguous LE int32 + nested LE float64 ----
seq 1 24 | tr '\n' ' ' > "$TMP/i32.txt"
printf 'PATH /dset_i32\nINPUT-CLASS TEXTIN\nINPUT-SIZE 32\nRANK 2\nDIMENSION-SIZES 4 6\nOUTPUT-CLASS IN\nOUTPUT-SIZE 32\nOUTPUT-ARCHITECTURE STD\nOUTPUT-BYTE-ORDER LE\n' > "$TMP/i32.conf"
python3 -c "print(' '.join(f'{i*0.5:.1f}' for i in range(1,9)))" > "$TMP/f64.txt"
printf 'PATH /grp/sub/dset_f64\nINPUT-CLASS TEXTFP\nINPUT-SIZE 64\nRANK 1\nDIMENSION-SIZES 8\nOUTPUT-CLASS FP\nOUTPUT-SIZE 64\nOUTPUT-ARCHITECTURE IEEE\nOUTPUT-BYTE-ORDER LE\n' > "$TMP/f64.conf"
h5import "$TMP/i32.txt" -c "$TMP/i32.conf" -o "$TMP/fix.h5" || {
  echo "FAIL fixture int32"
  exit 1
}
h5import "$TMP/f64.txt" -c "$TMP/f64.conf" -o "$TMP/fix.h5" || {
  echo "FAIL fixture float64"
  exit 1
}
# ---- negative fixtures: big-endian + chunked ----
printf 'PATH /dset_be\nINPUT-CLASS TEXTIN\nINPUT-SIZE 32\nRANK 2\nDIMENSION-SIZES 4 6\nOUTPUT-CLASS IN\nOUTPUT-SIZE 32\nOUTPUT-ARCHITECTURE STD\nOUTPUT-BYTE-ORDER BE\n' > "$TMP/be.conf"
h5import "$TMP/i32.txt" -c "$TMP/be.conf" -o "$TMP/fix.h5" || {
  echo "FAIL fixture big-endian"
  exit 1
}
printf 'PATH /dset_chunk\nINPUT-CLASS TEXTIN\nINPUT-SIZE 32\nRANK 2\nDIMENSION-SIZES 4 6\nOUTPUT-CLASS IN\nOUTPUT-SIZE 32\nCHUNKED-DIMENSION-SIZES 2 2\n' > "$TMP/chunk.conf"
h5import "$TMP/i32.txt" -c "$TMP/chunk.conf" -o "$TMP/fix.h5" || {
  echo "FAIL fixture chunked"
  exit 1
}

# 1. root listing
"$BIN/list_group" "$TMP/fix.h5" / | LC_ALL=C sort > "$TMP/got_root.txt"
printf 'dset_be\ndset_chunk\ndset_i32\ngrp\n' > "$TMP/want_root.txt"
if cmp -s "$TMP/got_root.txt" "$TMP/want_root.txt"; then
  ok "root listing"
else
  no "root listing"
fi

# 2. nested listings
if [ "$("$BIN/list_group" "$TMP/fix.h5" /grp)" = "sub" ]; then
  ok "group /grp"
else
  no "group /grp"
fi
if [ "$("$BIN/list_group" "$TMP/fix.h5" /grp/sub)" = "dset_f64" ]; then
  ok "group /grp/sub"
else
  no "group /grp/sub"
fi

# 3. dataset bytes equal h5dump binary output
"$BIN/read_dataset" "$TMP/fix.h5" /dset_i32 > "$TMP/got_i32.bin" || {
  no "read i32 runs"
}
h5dump -d /dset_i32 -o "$TMP/exp_i32.bin" -b "$TMP/fix.h5" >/dev/null
if cmp -s "$TMP/got_i32.bin" "$TMP/exp_i32.bin"; then
  ok "i32 bytes match h5dump"
else
  no "i32 bytes match h5dump"
fi
"$BIN/read_dataset" "$TMP/fix.h5" /grp/sub/dset_f64 > "$TMP/got_f64.bin" || {
  no "read f64 runs"
}
h5dump -d /grp/sub/dset_f64 -o "$TMP/exp_f64.bin" -b "$TMP/fix.h5" >/dev/null
if cmp -s "$TMP/got_f64.bin" "$TMP/exp_f64.bin"; then
  ok "f64 bytes match h5dump"
else
  no "f64 bytes match h5dump"
fi

# 4. unsupported layouts refuse honestly
if "$BIN/read_dataset" "$TMP/fix.h5" /dset_be 2>&1 | grep -q UNSUPPORTED; then
  ok "big-endian refused"
else
  no "big-endian refused"
fi
if "$BIN/read_dataset" "$TMP/fix.h5" /dset_chunk 2>&1 | grep -q UNSUPPORTED; then
  ok "chunked refused"
else
  no "chunked refused"
fi

# 5. C smoke test through the public ABI (needs binder elaboration,
#    so it is built with gprbuild, not bare gcc)
alr exec -- gprbuild -P "$ROOT/tests/c_smoke.gpr" >/dev/null || {
  no "c smoke build"
}
if "$BIN/e2e_c_smoke" "$TMP/fix.h5"; then
  ok "c smoke"
else
  no "c smoke"
fi

# 6. attributes (h5py fixture, libver=earliest for v1 headers).
#    Skipped gracefully when h5py is absent; CI installs it.
if python3 -c "import h5py" 2>/dev/null; then
  python3 "$ROOT/tests/make_attr_fixtures.py" "$TMP/attr.h5" || {
    echo "FAIL attr fixture"
    exit 1
  }
  "$BIN/list_attrs" "$TMP/attr.h5" / | LC_ALL=C sort > "$TMP/got_attr.txt"
  printf 'root_flt\nroot_int\n' > "$TMP/want_attr.txt"
  if cmp -s "$TMP/got_attr.txt" "$TMP/want_attr.txt"; then
    ok "attr root listing"
  else
    no "attr root listing"
  fi
  "$BIN/list_attrs" "$TMP/attr.h5" /dset | LC_ALL=C sort > "$TMP/got_dattr.txt"
  printf 'scale\nunits\nvec\n' > "$TMP/want_dattr.txt"
  if cmp -s "$TMP/got_dattr.txt" "$TMP/want_dattr.txt"; then
    ok "attr dataset listing"
  else
    no "attr dataset listing"
  fi
  for A in root_int root_flt; do
    "$BIN/read_attr" "$TMP/attr.h5" / "$A" > "$TMP/got_$A.bin" || {
      no "read attr $A runs"
    }
    h5dump -a "/$A" -o "$TMP/exp_$A.bin" -b "$TMP/attr.h5" >/dev/null
    if cmp -s "$TMP/got_$A.bin" "$TMP/exp_$A.bin"; then
      ok "attr $A bytes match h5dump"
    else
      no "attr $A bytes match h5dump"
    fi
  done
  "$BIN/read_attr" "$TMP/attr.h5" /dset scale > "$TMP/got_scale.bin" || {
    no "read attr scale runs"
  }
  h5dump -a /dset/scale -o "$TMP/exp_scale.bin" -b "$TMP/attr.h5" >/dev/null
  if cmp -s "$TMP/got_scale.bin" "$TMP/exp_scale.bin"; then
    ok "attr scale bytes match h5dump"
  else
    no "attr scale bytes match h5dump"
  fi
  if "$BIN/read_attr" "$TMP/attr.h5" /dset units 2>&1 | grep -q UNSUPPORTED; then
    ok "string attr refused"
  else
    no "string attr refused"
  fi
  if "$BIN/read_attr" "$TMP/attr.h5" /dset vec 2>&1 | grep -q UNSUPPORTED; then
    ok "array attr refused"
  else
    no "array attr refused"
  fi
  if "$BIN/read_attr" "$TMP/attr.h5" /dset nosuch 2>&1 | grep -q NOT_FOUND; then
    ok "missing attr reported"
  else
    no "missing attr reported"
  fi
  if "$BIN/e2e_c_smoke" "$TMP/fix.h5" "$TMP/attr.h5"; then
    ok "c smoke attrs"
  else
    no "c smoke attrs"
  fi
else
  echo "skip: h5py absent, attribute oracle skipped"
fi

echo "e2e: $pass passed, $fail failed"
exit "$fail"
