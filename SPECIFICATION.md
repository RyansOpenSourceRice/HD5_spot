# SPECIFICATION — hd5_spot v0.1.0

Authoritative behavioral contract. `DESIGN.md` explains why; this file says what.
`ROADMAP.md` records what is planned. Change the behavior → update this file
and `CHANGELOG.md` in the same change.

## 1. Scope

Phase-1 subset, read-only. Root package `Hd5_Spot`, crate/GPR `hd5_spot`.

- Superblock versions 0, 2, 3 (v1 was never used by the format).
- Version-1 object headers: dataspace (rank 1..8), datatype
  (fixed-point/integer and floating-point, little-endian, 1/2/4/8 bytes),
  contiguous data layout.
- Streaming element reads through caller-owned chunks.
- C API: `hd5_open`, `hd5_close`, `hd5_read_at`, `hd5_superblock`,
  `hd5_last_error`.
- Out of scope in v0.1.0: chunked/compact layouts, filters and
  compression, attributes, groups and links, big-endian data, variable
  length and compound datatypes, object header v2, writing.

## 2. Types

- `Byte_Buffer`: `array (Buffer_Index range <>) of Unsigned_8`, where
  `Buffer_Index` is `Positive range 1 .. Positive'Last - Max_Chunk_Size`.
- `File_Offset`: `Unsigned_64`, absolute byte offset into the file.
- `Signature`: `89 48 44 46 0D 0A 1A 0A` (`89 'H' 'D' 'F' CR LF SUB LF`).
- `Error_Kind`: None, Truncated, Bad_Signature, Bad_Version, Bad_Offset,
  Bad_Checksum, Bad_Layout, Unsupported, No_Space, Io_Error, Not_Open,
  Bad_Handle, Too_Many_Open.
- C ABI error codes (`Hd5_Spot.C_API`): `HD5_OK` = 0 through
  `HD5_TOO_MANY` = 12, in `Error_Kind` declaration order.

## 3. Rules

1. Bytes on disk are little-endian for all parsed metadata.
2. The first 8 bytes of a file must equal `Signature`; else `Bad_Signature`.
3. Superblock version must be 0, 2, or 3; else `Bad_Version`. Sizes of
   offsets/lengths must each be 2, 4, or 8; else `Bad_Version`.
4. `Superblock.Parse` needs a head chunk of at least 512 bytes; the
   buffer contract is `Pos + 512 <= Buf'Last + 1`.
5. `Dataset.Locate` needs a header chunk of at least 128 bytes holding
   one complete version-1 object header; continuation messages and
   version-2 headers are `Unsupported`.
6. Only rank 1..8 dataspaces with 4-byte v1 dimensions are accepted.
7. Only fixed-point and floating-point datatypes, element size 1/2/4/8,
   little-endian, are accepted. Big-endian data is `Unsupported`.
8. Only contiguous layouts are accepted. Chunked, compact, and filtered
   datasets are `Unsupported`. `Data_Size` is the exact product
   `elems * elem_size`; wrap in the product is `Unsupported`, and an
   end past `Unsigned_64'Last` is `Bad_Offset`.
9. `Next_Segment` splits `[Offset, Offset + Size)` into caller-sized
   pieces (`Want` in `1 .. Max_Read_Chunk`); an exhausted plan yields
   `Truncated`, never an empty read.
10. `Stream_File.Read_At` reads exactly `Buf'Length` bytes at an absolute
    offset. Short reads at end-of-file are `Io_Error`, because callers
    size reads from parsed metadata and a short read is corruption, not
    a partial result.
11. No unit loads a whole file. Metadata parses take caller chunks;
    element reads are caller-planned segments. A 500 TiB file uses the
    same code path as a 5 KiB file, bounded by caller chunk size.
12. The writer (`Hd5_Spot.Writer`) returns `Unsupported` for every call
    in v0.1.0. The procedure shapes are published so the C ABI stays
    stable when writing lands.
13. The C boundary never propagates an Ada exception. Every wrapper
    catches all exceptions and returns a code; `hd5_last_error` text is
    valid until the next call on the calling thread's sequence.
14. All `src/` parsing units are `SPARK_Mode => On`. `Stream_File` and
    `C_API` are `SPARK_Mode => Off` (C pointers, OS I/O); the boundary
    and its audit rule are documented in `DESIGN.md`.
15. Silver (absence of run-time errors) is the starting point, proven
    with `gnatprove --mode=silver --level=2 --checks-as-errors=on`.
    Higher assurance levels are future milestones, not present claims.

## 4. Verification

`alr build`, AUnit suites via `alr test` (Superblock + Streaming: synthetic
superblocks, object-header walk, chunked plan, temp-file round-trip with
offset-0 regression, C open/read/close),
`gnatprove --mode=silver --level=2` with zero unproved checks.
End-to-end oracle checks against files produced by third-party HDF5
tooling arrive with group traversal (ROADMAP v0.3.0); until then every
driver uses synthetic buffers plus temp files, so no external fixture
can silently change the suite.
