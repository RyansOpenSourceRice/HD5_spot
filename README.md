# HD5_spot

[![License](https://img.shields.io/badge/license-Apache--2.0-blue?style=flat-square)](LICENSE)
[![SPARK](https://img.shields.io/badge/SPARK-Silver%20(starting%20point)-teal?style=flat-square)](SPECIFICATION.md)
[![Tests](https://img.shields.io/badge/tests-present%20from%20day%20one-green?style=flat-square)](tests/)
[![Status](https://img.shields.io/badge/status-early%20build%2C%20subset%20read--only-orange?style=flat-square)](ROADMAP.md)

Pure-Ada HDF5 reader with a C API. The goal is a multi-year path to a
full HDF5 reader/writer in Ada with SPARK assurance. The starting point
is SPARK Silver plus tests — not the end state.

> **Early-build notice.** This repository is under active construction.
> Phase 1 reads a subset only: superblock versions 0/2/3 plus contiguous,
> little-endian integer/float datasets through a streaming API. Chunked,
> compressed, compact, and attribute-heavy files are reported as
> `Unsupported`, never misread. Writing is not implemented yet. See
> `ROADMAP.md` for what works, what does not, and what is planned.

## Why this shape

- **Streaming first.** No unit ever loads a whole file. Callers pass
  fixed-size chunks plus 64-bit offsets, so the same code path serves a
  kilobyte test file and a 500 TiB archive.
- **Platform-agnostic Ada.** The parsing core uses only standard Ada
  2022 and `Interfaces`. File I/O goes through one thin
  `Ada.Streams.Stream_IO` backend. Linux x86_64 is the baseline;
  anything with a 64-bit Ada toolchain is expected to work.
- **C-callable.** `Hd5_Spot.C_API` exports `hd5_open`, `hd5_close`,
  `hd5_read_at`, and `hd5_superblock` with a stable error-code ABI, so
  C programs can call the library without an Ada toolchain.

## Layout

```text
src/        library (Hd5_Spot + Superblock/Dataset/Stream_File/Writer/C_API)
tests/      superblock + streaming drivers (tests.gpr)
examples/   open_info / read_chunk / stream_sum (examples.gpr, ROADMAP v0.2.0)
```

## Build / test / prove

```sh
alr build
gprbuild -P tests/tests.gpr && ./bin/test_superblock && ./bin/test_streaming
alr exec -- gnatprove -P hd5_spot.gpr --mode=silver --level=2 --checks-as-errors=on
```

`main` is protected; work lands via `dev` and reviewed pull requests.

## Spec / design / roadmap

- `SPECIFICATION.md` — behavioral contract (numbered rules).
- `DESIGN.md` — rationale: why streaming-first, where the SPARK
  boundary sits, which CI jobs are skipped and why.
- `ROADMAP.md` — what works, what does not, and the phase plan.
- `AGENTS.md` — instructions for agentic contributors.

## Trademark note

HDF5 is developed by The HDF Group. All product names, logos, and brands
are property of their respective owners. This project is independent and
is not affiliated with or endorsed by The HDF Group.

## License

Apache-2.0 — see `LICENSE`. Third-party notices in
`THIRD_PARTY_NOTICES.md`. Cite via `CITATION.cff`.
