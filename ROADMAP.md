# Roadmap

Silver is the starting point, not the end state. Tests ship from day one.
Each entry below moves the contract in `SPECIFICATION.md` and records the
delta in `CHANGELOG.md` in the same change.

## Works today (v0.4.0)

- Superblock parse: versions 0/2/3, sizes of offsets/lengths 2/4/8.
- Object-header v1 walk (16-byte prefix, aligned messages) plus
  continuation following (bounded, normalized image).
- Dataspace rank 1..8 (length-sized dims), LE integer/float datatype,
  contiguous layout (v3/v4), dataset locate.
- Old-style group traversal: symbol-table message, B-tree v1, SNOD,
  local heap, path resolution, bounded listing.
- Attribute reads: message 0x000C v1/v2/v3, scalar LE integer/float
  values; listing, size query, exact-size value reads.
- Streaming element reads, `read_dataset` and `read_attr` to stdout.
- C API: `hd5_open`, `hd5_close`, `hd5_read_at`, `hd5_superblock`,
  `hd5_last_error`, `hd5_list_names`, `hd5_list_attrs`,
  `hd5_attr_size`, `hd5_read_attr` (+ `include/hd5_spot.h`).
- AUnit suites (29 routines) via `alr test`; E2E oracle
  (`tests/e2e_oracle.sh`) green against `h5import` + `h5py` fixtures.
- `gnatprove --mode=silver --level=2 --checks-as-errors=on` clean.

## Does NOT work yet (explicit non-goals for v0.1.0)

Chunked/compact/filtered datasets, compression, attributes, groups and
links, object header v2, big-endian data, variable-length/compound/enum
datatypes, any writing. These return `Unsupported`, never a misread.

## Phases (v0.4.0 complete)

- v0.4.0: scalar attribute reads (names, sizes, values), object
  header continuation following, two more examples, h5py E2E
  fixtures, three more C API functions (no new error codes).
- v0.5.0: write path (superblock + contiguous datasets), round-trip
  verification against third-party tooling.
- v0.6.0: chunked reads, then filters (shuffle, deflate) via a C `zlib`
  shim outside the SPARK boundary.
- v1.0.0: stabilized C ABI, proof level above Silver on the parsing core,
  500 TiB streaming soak tests.

## Non-goals (v1 horizon)

Parallel I/O, virtual datasets, user-defined filters, language bindings
beyond C.
