# Roadmap

Silver is the starting point, not the end state. Tests ship from day one.
Each entry below moves the contract in `SPECIFICATION.md` and records the
delta in `CHANGELOG.md` in the same change.

## Works today (v0.1.0)

- Superblock parse: versions 0/2/3, sizes of offsets/lengths 2/4/8.
- Object-header v1 walk: dataspace rank 1..8, LE integer/float datatype,
  contiguous layout locate.
- Streaming plan (`Next_Segment`) and `Stream_IO` range reads.
- C API: `hd5_open`, `hd5_close`, `hd5_read_at`, `hd5_superblock`,
  `hd5_last_error`.
- `gnatprove --mode=silver --level=2 --checks-as-errors=on` clean.

## Does NOT work yet (explicit non-goals for v0.1.0)

Chunked/compact/filtered datasets, compression, attributes, groups and
links, object header v2, big-endian data, variable-length/compound/enum
datatypes, any writing. These return `Unsupported`, never a misread.

## Phases

- v0.2.0: AUnit migration of the test drivers, three single-file examples
  (`open_info`, `read_chunk`, `stream_sum`), `alr test` wiring.
- v0.3.0: group traversal (B-tree v1, local heap), attribute reads,
  end-to-end oracle suite against third-party-produced fixtures.
- v0.4.0: write path (superblock + contiguous datasets), round-trip
  verification against third-party tooling.
- v0.5.0: chunked reads, then filters (shuffle, deflate) via a C `zlib`
  shim outside the SPARK boundary.
- v1.0.0: stabilized C ABI, proof level above Silver on the parsing core,
  500 TiB streaming soak tests.

## Non-goals (v1 horizon)

Parallel I/O, virtual datasets, user-defined filters, language bindings
beyond C.
