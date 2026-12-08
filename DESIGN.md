# DESIGN — hd5_spot v0.4.0

Audience: the next maintainer re-deriving the architecture. `SPECIFICATION.md`
is the contract; this file is the reasoning. `ROADMAP.md` is the direction.

## Why streaming-first

HDF5 files in the wild range from kilobytes to hundreds of terabytes.
A library that loads whole files fails exactly where the format matters
most. Every parse therefore takes a caller-owned chunk plus an absolute
64-bit offset, and every element read is a caller-planned segment
(`Dataset.Next_Segment`). The 500 TiB goal is a design input now, not a
later retrofit: fixed-size scratch buffers, no per-element allocation,
offset arithmetic guarded against 64-bit wrap in the SPARK contracts.

## Why the SPARK boundary sits where it does

- `Hd5_Spot`, `Superblock`, `Dataset`, `Symbol`, `Attributes`,
  `Writer`: `SPARK_Mode => On`. Pure buffer math, provable at Silver
  today, higher levels later.
- `Stream_File`: `SPARK_Mode => Off`. It wraps `Ada.Streams.Stream_IO`,
  which is outside the SPARK subset. It does no parsing — it moves bytes
  into caller buffers and converts OS failures to `Error_Kind`.
- `Groups`: `SPARK_Mode => Off`. It orchestrates I/O between SPARK
  parsing steps (header size probe, exact block read, parse, repeat).
  Every address is range-checked before the read that uses it, cycles
  are cut by the node cap, depth by `Max_Tree_Depth`. The walk logic is
  straight-line and bounded; the proofs stay where the byte-level
  invariants live (the `Symbol` parsers).
- `C_API`: `SPARK_Mode => Off`. C pointers, NUL-terminated strings, and
  a process-global error text cannot be expressed in SPARK. It only
  marshals; every wrapper catches all exceptions so none cross into C.

This is the same thin-shim discipline as the operator's `pcapng_in_ada`
reference: unprovable surface area is minimized and fenced, the core
stays provable.

## Why platform-agnostic Ada with a Linux x86_64 baseline

The parsing core uses only Ada 2022 and `Interfaces`, with no
endianness, word-size, or OS assumptions beyond "8-bit bytes". The one
platform-sensitive point is `Stream_IO.Count` width for 64-bit seeks;
Linux x86_64 (64-bit counts) is the verified baseline, and any 64-bit
Ada target is expected to work. Narrow-count targets would surface as
`Bad_Offset`, never as silent truncation. No POSIX or Win32 calls exist
in the tree.

## Why the writer is a stub in v0.1.0

Publishing the `Writer` and C shapes now freezes the ABI that C callers
program against, while the `Unsupported` returns make the gap explicit
instead of half-working. Read paths must be oracle-verified before any
byte the writer emits can be trusted.

## Root-directory budget

Required governance files exceed the 8-file soft budget at the root
(alire/GNAT descriptors, pre-commit, Renovate, license, plus nine
governance documents). The overflow is intentional: the file names are
mandated by the operator's repository standards, and grouping them into
a subdirectory would break contributor expectations. This note is the
documented reason.

## CI job disposition

- `pre-commit` (Betterleaks, Codespell, hygiene): runs, gate.
- `build-test-prove`: runs — `alr build`, `tests.gpr` drivers,
  `gnatprove --mode=silver --level=2 --checks-as-errors=on`.
- `sast` (OpenGrep): runs; Ada is outside its rule coverage, so it
  surfaces findings on workflows, docs, and scripts while GNATprove
  covers the Ada assurance.
- `container` (Trivy): skipped — no container image in this repo.
- `dynamic` (Nyx): deferred — no standalone runtime to probe yet; the
  malformed-input drivers plus the future differential oracle are the
  dynamic surface until a CLI probe exists.
- `reliability` (Plumbline): skipped — no LLM or agent code in this repo.
- Scorecard workflow: runs (pinning and permissions hygiene).

## Why headers are normalized before parsing

`Read_At` is exact: short reads are corruption, not partial results.
Object headers near end-of-file are shorter than any fixed window, so
every header read is two-step — 16-byte prefix for the message-area
size, then exactly that block (capped at 4 KiB, else Unsupported).
The walkers additionally tolerate short chunks with `Truncated`, so a
prefix-sized slice never misparses.

Modern writers spill messages into continuation blocks (h5py puts
even small attribute sets and the symbol-table message there), so
the Groups reader follows message 0x0010 (bounded: 4 blocks, image
capped at 4 KiB) and assembles one normalized image — synthesized v1
prefix, 8-byte aligned messages — before any walk runs. Every parser
(`Symbol`, `Dataset`, `Attributes`) therefore sees a single uniform
shape and stays continuation-oblivious; the one choke point carries
the bound and the cycle cut. Continuation pointers decode with the
superblock's offset/length sizes, and malformed pointers are
`Bad_Offset`, never followed blindly.

## Format lessons (against real files, not memory)

Four places where the first implementation encoded folklore and the
E2E oracle against `h5import` output corrected it. Each is pinned by a
fixture or an AUnit case, not by recollection:

- Version-1 object headers have a 16-byte prefix (a second reserved
  word follows the size field) and messages are 8-byte aligned with
  padding counted in the stored size.
- A version-0 superblock ends with a full symbol-table *entry*; the
  root header address is its second field, not a trailing address.
- Version-3/4 contiguous layout messages are `version, class, address,
  size` — no dimensionality byte (that belongs to versions 1/2).
- Version-1 dataspace dimensions are length-sized, all current sizes
  first, then all maxima; permutation indices are rejected.
- Attribute messages live twice: inline and in continuation blocks.
  The first h5py fixtures proved the reader had to follow message
  0x0010 before any attribute work — the symbol-table message rides
  in the continuation too, so group traversal needed it as well.
- Version-3 attribute messages add a charset byte after the size
  fields (12-byte fixed header, not 8); versions 1 and 2 differ only
  in field padding.

## Why AUnit cases live at package-body level

`AUnit.Test_Suites.Add_Test` keeps `T.all'Unchecked_Access` to the
case object. Function-local cases dangle after `Suite` returns; the
resulting stack reuse crashed the runner with zero output (the text
reporter only prints at the end, which hid the location for a full
bisect). Every suite therefore declares its cases at package-body
level, where they live for the program. Heap allocation would also
work but diverges from the surrounding suites for no gain.

## Why attribute fixtures come from h5py

`h5import` cannot write attributes at all, so the v0.4.0 oracle
generates them with h5py pinned to `libver='earliest'` (superblock v0,
version-1 object headers and attribute messages — the supported
subset, verified byte-by-byte before any assertion runs). The version
pin is load-bearing: newer encodings write object-header v2, which is
honestly Unsupported, and an unpinned generator would silently move
the fixtures out from under the suite. The `h5py` dependency touches
only `tests/` (never `src/`), installed via pip in CI and skipped
gracefully when absent locally.

## Rejected alternatives

- Wrapping `libhdf5` with a thin binding: faster, but inherits C memory
  safety as the assurance ceiling and defeats the project's purpose.
- Whole-file reads with `mmap`-style access: simpler parsers, but caps
  the library below its stated scale goal from day one.
- Mirroring the `H5F/H5D/H5S` API surface: familiarity at the cost of a
  large, unprovable contract; the small `hd5_*` surface stays provable.

## References

- HDF Group, *HDF5 File Format Specification* (canonical, versioned):
  <https://docs.hdfgroup.org/documentation/hdf5/latest/_f_m_t3.html>
- HDF5 format PDF mirror (Version 2.0, via NASA Earthdata):
  <https://www.earthdata.nasa.gov/s3fs-public/imported/apdxa_h5-format.pdf>
  — kept as a stable offline-readable copy; the canonical link above
  wins on any discrepancy.
