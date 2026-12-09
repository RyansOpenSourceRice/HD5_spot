# Roadmap

Silver is the starting point, not the end state. Tests ship from day one.
Each entry below moves the contract in `SPECIFICATION.md` and records the
delta in `CHANGELOG.md` in the same change.

## Works today (v0.10.0)

- Superblock parse: versions 0/2/3, sizes of offsets/lengths 2/4/8.
  Superblock v2 write with Jenkins checksum.
- Object-header v1 walk (16-byte prefix, aligned messages) plus
  continuation following (bounded, normalized image).
- Dataspace rank 1..8 (length-sized dims), LE integer/float datatype,
  contiguous layout (v3/v4) and unfiltered chunked v3 (single leaf
  B-tree, exact division, at most 64 chunks), shuffle/deflate
  chunk filters via the C `zlib` shim (single leaf, mask zero,
  1 MiB logical-chunk cap), dataset locate with a validated chunk
  map plus stored sizes.
- Old-style group traversal: symbol-table message, B-tree v1, SNOD,
  local heap, path resolution, bounded listing.
- Attribute reads: message 0x000C v1/v2/v3, scalar LE integer/float
  values; listing, size query, exact-size value reads.
- Multi-dataset nested-group file creation (v2 superblock, one
  header per group, B-tree/SNOD/heap per group, contiguous
  datasets, streamed values), verified by h5dump/h5ls/h5py and a
  byte-identical read-back plus the differential compat oracle
  (Ada/C/h5py producers crossed with our/h5dump/h5py readers).
- Creation-time scalar attribute writes (v0.8.0): 0x000C version-1
  messages inline in root, group, or dataset headers; little-endian
  integer/float values. Verified through our reader, h5dump and
  h5py, with Ada/C producers byte-identical.
- Chunked writes (v0.9.0): one chunk B-tree leaf per dataset, exact
  division, at most 64 chunks, 1 MiB per chunk. v3 chunked layout
  plus row-major keys; the caller's row-major value is scattered
  into equal-sized payloads. Mixed contiguous/chunked files verified
  through our reader, h5dump, h5ls and h5py, with Ada/C producers
  byte-identical.
- Filtered chunk writes (v0.10.0): version-1 pipeline messages with
  shuffle, deflate, or shuffle+deflate; per-chunk stored sizes drive
  the B-tree keys and payload addresses, so deflate may expand a
  chunk while the mask stays zero. Verified through our reader,
  h5dump, h5ls and h5py, with Ada/C producers byte-identical and a
  1 MiB incompressible fixture crossing the stored-size cap.
- Streaming element reads, `read_dataset` and `read_attr` to stdout,
  `write_dataset` to new files.
- C API: `hd5_open`, `hd5_close`, `hd5_read_at`, `hd5_superblock`,
  `hd5_last_error`, `hd5_list_names`, `hd5_list_attrs`,
  `hd5_attr_size`, `hd5_read_attr`, `hd5_write_dataset_file`,
  `hd5_write_multi_file` (+ `include/hd5_spot.h`).
- AUnit suites (62 routines) via `alr test`; E2E oracle
  (`tests/e2e_oracle.sh`) green against `h5import` + `h5py` fixtures
  plus our own written files, h5import chunked fixtures, and h5py
  single/multi rank-1/rank-2 chunked fixtures plus shuffle,
  deflate, and shuffle+deflate fixtures with a fletcher32
  refusal, plus multi-dataset nested-group writes and
  attribute-carrying files.
- Differential compat oracle (`tests/compat.sh`, CI `compat` job)
  green: Ada/C/h5py producers crossed with our/h5dump/h5py readers.
- `gnatprove --mode=silver --level=2 --checks-as-errors=on` clean.

## Does NOT work yet

Compact datasets, object header v2, big-endian data,
variable-length/compound/enum datatypes, dense attribute storage,
attributes on existing files, and symbolic links. Reads of
unsupported structures return `Unsupported`, never a misread; the
writer refuses them before emitting a byte.

### Chunked write gaps (v0.10.0 -> next chunk milestone)

- **Partial-edge chunks.** Chunk dims must divide their dataset
  dims exactly, matching the reader; HDF5 allows chunks larger than
  the remaining edge.
- **Multi-leaf and deeper chunk B-trees.** One leaf holds 64 chunks;
  larger grids need tree growth and descent on read.
- **Streaming values above 1 MiB.** Chunked writes keep the v0.5.0
  per-value cap; true streaming chunk emission is later work.

### Attribute write gaps (v0.8.0 -> next attribute milestone)

- **Append/rewrite on existing files.** The writer is single-shot;
  adding an attribute to an existing object needs header growth or
  relocation plus free-space handling.
- **Continuation-block emission.** Attributes are inline only, and
  the 4 KiB per-header cap keeps that true. Readers already follow
  other writers' continuations.
- **Dense/fractal-heap attribute storage** for large sets.
- **Array, string, enum, compound, variable-length, and big-endian
  attribute values** (scalar little-endian integer/float only).
- **Shared datatype/dataspace references** inside attribute
  messages.

### Read coverage still to come (v0.11.0+)

Each of these is one milestone, promoted from `Unsupported` only
with its own oracle fixtures:

- **Object header v2** (`OHDR`/`OCHK`): flag-dependent optional
  fields, 4-byte message headers, chunk checksums, and new-style
  group links (link-info + link messages) instead of symbol tables.
  Fixtures: `h5py(libver='latest')` and `h5repack`. Largest single
  read gap for modern files.
- **Compact datasets**: layout v3 class 0, inline size + data at
  `body+4`, a compact message/inline cap (currently the 120-byte
  dataset message ceiling), and a `Dataset_View` inline cursor.
  Fixtures: h5py low-level `dcpl.set_layout(h5py.h5d.COMPACT)`.
- **Dense/fractal-heap attributes**: attribute-info message,
  fractal-heap direct/indirect blocks, and B-tree v2. Fixtures:
  h5py objects with more than 8 attributes (writes dense storage).

## Phases (v0.10.0 complete)

- v0.5.0: write path (v2 superblock + one contiguous dataset per
  file), layout planner, three structural lessons (K-sized nodes,
  heap free block, padded sizes), write/read examples, h5dump
  round-trip E2E, one more C API function (no new error codes).
- v0.6.0: single-chunk unfiltered reads (chunked v3 layout +
  v1 B-tree fast path, NIL padding dropped in header normalization).
- v0.6.1: multi-chunk unfiltered reads (exact division, single
  leaf B-tree, 64-chunk cap, generic rank scatter with order and
  overlap validation).
- v0.6.2: chunk filters (shuffle, deflate) via a C `zlib` shim
  outside the SPARK boundary.
- v0.7.0: multi-dataset and nested-group writes (planner and encoder
  generalization of the v0.5.0 single-dataset path; still contiguous
  little-endian integer/float values only).
- v0.8.0: attribute writes (creation-time scalar little-endian
  integer/float `0x000C` messages mirroring the v0.4.0 read subset,
  inline headers up to 4 KiB; append and dense storage tracked
  above).
- v0.9.0: chunked writes (chunked layout and chunk indexing on
  write, unfiltered and exact-division, verified against the v0.6.0
  read path; single-shot, streaming later).
- v0.10.0: filtered chunk writes (shuffle/deflate, version-1
  pipeline message, stored-size-driven B-tree keys, two-pass
  compression; single-shot, >1 MiB streaming later).
- v0.11.0+: remaining HD5 read coverage — object header v2 with
  new-style group links, compact datasets, dense and fractal-heap
  attribute storage — each promoted from `Unsupported` to supported
  with oracle fixtures in its own milestone.
- v1.0.0: stabilized C ABI, proof level above Silver on the parsing core,
  500 TiB streaming soak tests.

## Non-goals (v1 horizon)

Parallel I/O, virtual datasets, user-defined filters, language bindings
beyond C.
