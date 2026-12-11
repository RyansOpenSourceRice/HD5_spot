--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Chunk filter decompression (v0.6.2) and compression (v0.10.0).
--  SPARK_Mode is Off: this unit binds the C zlib shim and shuffling
--  helper, both outside the SPARK subset. All parsing (filter
--  pipeline, B-tree map) stays in the SPARK units; this unit only
--  transforms validated byte ranges. Rationale in DESIGN.md.

pragma SPARK_Mode (Off);

package Hdf5_Spot.Filters is

   --  Inflate Stored (1 .. Stored_Len, zlib stream) into Logical
   --  (1 .. Logical_Len). Lengths are exact: success requires the
   --  stream to decompress to exactly Logical_Len bytes. Corrupt
   --  streams are Io_Error, caller size bugs are Bad_Layout.
   procedure Inflate
     (Stored      : Byte_Buffer;
      Stored_Len  : Natural;
      Logical     : out Byte_Buffer;
      Logical_Len : Natural;
      Error       : out Error_Kind);

   --  Reverse the HDF5 byte shuffle: Shuffled holds Elem_Size blocks
   --  of N bytes; Logical receives the transposed elements.
   --  Lengths must match and divide evenly by Elem_Size.
   procedure Unshuffle
     (Shuffled    : Byte_Buffer;
      Shuffled_Len : Natural;
      Logical     : out Byte_Buffer;
      Logical_Len : Natural;
      Elem_Size   : Positive;
      Error       : out Error_Kind);

   --  One filtered chunk: inflate then unshuffle as flagged.
   --  Stored (1 .. Stored_Len) is the on-disk bytes;
   --  Logical (1 .. Logical_Len) receives Chunk_Bytes.
   --  Neither flag set is Unsupported (caller bug: use a copy).
   procedure Decompress_Chunk
     (Stored      : Byte_Buffer;
      Stored_Len  : Natural;
      Logical     : out Byte_Buffer;
      Logical_Len : Natural;
      Has_Shuffle : Boolean;
      Has_Deflate : Boolean;
      Elem_Size   : Positive;
      Error       : out Error_Kind);

   --  Write-side mirror (v0.10.0): shuffle then deflate the logical
   --  chunk into Stored. Stored must hold Max_Stored_Chunk bytes;
   --  Stored_Len receives the exact stored size (equal to
   --  Logical_Len for shuffle-only). Level is 0 .. 9 (deflate only).
   --  Neither flag set is Unsupported.
   procedure Compress_Chunk
     (Logical     : Byte_Buffer;
      Logical_Len : Natural;
      Stored      : out Byte_Buffer;
      Stored_Len  : out Natural;
      Has_Shuffle : Boolean;
      Has_Deflate : Boolean;
      Elem_Size   : Positive;
      Level       : Natural;
      Error       : out Error_Kind);

end Hdf5_Spot.Filters;
