# DESIGN — hd5_spot v0.1.0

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

- `Hd5_Spot`, `Superblock`, `Dataset`, `Symbol`, `Writer`:
  `SPARK_Mode => On`. Pure buffer math, provable at Silver today,
  higher levels later.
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

## Why headers are read prefix-first

`Read_At` is exact: short reads are corruption, not partial results.
Object headers near end-of-file are shorter than any fixed window, so
every header read is two-step — 16-byte prefix for the message-area
size, then exactly that block (capped at 4 KiB, else Unsupported).
The walkers additionally tolerate short chunks with `Truncated`, so a
prefix-sized slice never misparses.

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
