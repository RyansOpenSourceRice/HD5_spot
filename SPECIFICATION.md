# SPECIFICATION — hd5_spot v0.3.0

Authoritative behavioral contract. `DESIGN.md` explains why; this file says what.
`ROADMAP.md` records what is planned. Change the behavior → update this file
and `CHANGELOG.md` in the same change.

## 1. Scope

Group-traversal subset, read-only. Root package `Hd5_Spot`, crate/GPR `hd5_spot`.

- Superblock versions 0 (root via the symbol-table entry's header
  address), 2, 3 (root via the object-header address).
- Version-1 object headers: 16-byte prefix, messages 8-byte aligned,
  stored sizes include padding.
- Dataspace: rank 1..8, length-sized dimensions (all current sizes,
  then all maxima); permutation indices are Unsupported.
- Datatype: fixed-point/integer and floating-point, little-endian,
  1/2/4/8 bytes.
- Data layout: contiguous, message versions 3/4
  (version, class, address, size); other classes are Unsupported.
- Old-style groups: symbol-table message (0x0011), version-1 group
  B-trees, SNOD nodes, local heaps, link-name extraction.
- Path resolution (`/a/b`, `a/b`; `""` and `"/"` mean root) with
  Not_Found for missing components.
- Streaming element reads and single-group listing through
  caller-owned chunks.
- C API: `hd5_open`, `hd5_close`, `hd5_read_at`, `hd5_superblock`,
  `hd5_last_error`, `hd5_list_names`.
- Out of scope in v0.3.0: chunked/compact/filtered datasets, attributes,
  object header v2, big-endian data, variable length/compound/enum
  datatypes, symbolic links (whole-group Unsupported on encounter),
  B-tree descent beyond Max_Tree_Depth levels or Max_Tree_Nodes nodes,
  groups above Max_Links entries, names above Max_Name_Len bytes,
  messages above 120 bytes, headers above 4 KiB (all Unsupported,
  never a misread). Writing is not implemented yet.

## 2. Types

- `Byte_Buffer`: `array (Buffer_Index range <>) of Unsigned_8`, where
  `Buffer_Index` is `Positive range 1 .. Positive'Last - Max_Chunk_Size`.
- `File_Offset`: `Unsigned_64`, absolute byte offset into the file.
- `Signature`: `89 48 44 46 0D 0A 1A 0A` (`89 'H' 'D' 'F' CR LF SUB LF`).
- `Error_Kind`: None, Truncated, Bad_Signature, Bad_Version, Bad_Offset,
  Bad_Checksum, Bad_Layout, Unsupported, No_Space, Io_Error, Not_Open,
  Bad_Handle, Too_Many_Open, Not_Found.
- C ABI error codes (`Hd5_Spot.C_API`): `HD5_OK` = 0 through
  `HD5_NOT_FOUND` = 13, in `Error_Kind` declaration order. New codes
  are appended, never inserted, so existing codes stay stable.
- Caps: `Max_Links` = 256 (entries per group listing, per B-tree node,
  per SNOD), `Max_Name_Len` = 256, `Max_Tree_Nodes` = 64,
  `Max_Tree_Depth` = 8, `Header_Chunk` = 4096, `Max_Components` = 8
  path components of `Max_Comp_Len` = 255 bytes.

## 3. Rules

1. Bytes on disk are little-endian for all parsed metadata.
2. The first 8 bytes of a file must equal `Signature`; else `Bad_Signature`.
3. Superblock version must be 0, 2, or 3; else `Bad_Version`. Sizes of
   offsets/lengths must each be 2, 4, or 8; else `Bad_Version`. Version 0
   roots resolve through the root symbol-table entry's header address;
   versions 2/3 through the root object-header address.
4. `Superblock.Parse` needs a head chunk of at least 512 bytes; the
   buffer contract is `Pos + 512 <= Buf'Last + 1`.
5. Version-1 object headers have a 16-byte prefix; messages are 8-byte
   aligned and the stored size includes padding. `Dataset.Locate` and
   `Symbol.Parse_Header` take the sizes of offsets and lengths and a
   chunk spanning the header block; continuation data and version-2
   headers are `Unsupported`.
6. Only rank 1..8 dataspaces are accepted, with length-sized dimensions
   (all current sizes, then all maxima when the flag is set).
   Permutation indices are `Unsupported`. Messages above 120 bytes are
   `Unsupported` (rank ceiling of the walker).
7. Only fixed-point and floating-point datatypes, element size 1/2/4/8,
   little-endian, are accepted. Big-endian data is `Unsupported`.
8. Only contiguous layouts (message versions 3/4) are accepted. Chunked,
   compact, filtered, and virtual datasets are `Unsupported`.
   `Data_Size` is the exact product `elems * elem_size`; wrap in the
   product is `Unsupported`, and an end past `Unsigned_64'Last` is
   `Bad_Offset`.
9. `Next_Segment` splits `[Offset, Offset + Size)` into caller-sized
   pieces (`Want` in `1 .. Max_Read_Chunk`); an exhausted plan yields
   `Truncated`, never an empty read.
10. `Stream_File.Read_At` reads exactly `Buf'Length` bytes at an absolute
    offset. Short reads at end-of-file are `Io_Error`, because callers
    size reads from parsed metadata and a short read is corruption, not
    a partial result. Object headers are read prefix-first for the
    message-area size, then exactly, so headers near EOF work.
11. No unit loads a whole file. Metadata parses take caller chunks;
    element reads are caller-planned segments. A 500 TiB file uses the
    same code path as a 5 KiB file, bounded by caller chunk size.
12. Group listing walks B-tree nodes (bounded by `Max_Tree_Nodes` and
    `Max_Tree_Depth`), SNOD entries, and the local heap, resolving each
    link name from the heap data segment. Symbolic-link entries make the
    whole call `Unsupported`; over-cap groups, names, or depths are
    `Unsupported`, never truncated silently. Missing path components are
    `Not_Found`.
13. The writer (`Hd5_Spot.Writer`) returns `Unsupported` for every call.
    The procedure shapes are published so the C ABI stays stable when
    writing lands.
14. The C boundary never propagates an Ada exception. Every wrapper
    catches all exceptions and returns a code; `hd5_last_error` text is
    valid until the next call on the calling thread's sequence. C
    programs that statically link the library must call `adainit` before
    the first `hd5_*` call and `adafinal` after the last (standard GNAT
    practice; see `tests/e2e_c_smoke.c`).
15. All `src/` parsing units are `SPARK_Mode => On`. `Stream_File`,
    `Groups`, and `C_API` are `SPARK_Mode => Off` (C pointers, OS I/O,
    traversal orchestration); the boundary and its audit rule are
    documented in `DESIGN.md`.
16. Silver (absence of run-time errors) is the starting point, proven
    with `gnatprove --mode=silver --level=2 --checks-as-errors=on`.
    Higher assurance levels are future milestones, not present claims.

## 4. Verification

`alr build`, AUnit suites via `alr test` (Superblock + Streaming +
Symbol: 23 routines on synthetic structures), `gnatprove
--mode=silver --level=2` with zero unproved checks, and the E2E oracle
(`tests/e2e_oracle.sh`): fixtures generated with `h5import`, group
listings and dataset bytes diffed against `h5ls`/`h5dump`, negatives
(big-endian, chunked) refused, plus a C smoke test built with
`gprbuild` (binder elaboration) against the public header.
