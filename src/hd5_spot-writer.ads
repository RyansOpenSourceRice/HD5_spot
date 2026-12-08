--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Writer, v0.5.0: single contiguous-dataset files. Encoders for the
--  version-2 superblock, the root-group structures (symbol table,
--  one-link B-tree, one-entry SNOD, local heap), and version-1
--  dataset headers (dataspace, datatype, contiguous layout), plus
--  the file-layout planner that assigns every address. Layouts per
--  the HDF5 File Format Specification (see DESIGN.md References);
--  byte patterns mirror what h5import and h5py emit.

pragma SPARK_Mode (On);

with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;

package Hd5_Spot.Writer is

   --  Target superblock version for files this library writes.
   Write_Version : constant Unsigned_8 := 2;

   --  Fixed sizes of offsets/lengths in written files.
   Write_Offset_Size : constant Natural := 8;
   Write_Length_Size : constant Natural := 8;

   --  Version-1 group B-tree node size readers load (K=16
   --  internal sizing: 8 byte head, two sibling addresses,
   --  33 keys and 32 children of 8 bytes).
   Btree_1_Size : constant Natural := 544;

   --  Version-1 SNOD node size readers load (2K entries with the
   --  K=4 leaf default: 8 byte head, eight 40 byte entries).
   Snod_1_Size : constant Natural := 328;

   --  Dtype order bytes: signed and unsigned fixed-point, float.
   Order_Signed_LE   : constant Unsigned_8 := 16#08#;
   Order_Unsigned_LE : constant Unsigned_8 := 16#00#;
   Order_Float_LE    : constant Unsigned_8 := 16#20#;

   --  File layout for one single-dataset file (offsets are 8,
   --  lengths are 8). The metadata image covers file bytes
   --  [0 .. Meta_End); the value follows at Data_Addr.
   type File_Layout is record
      Root_Addr   : File_Offset;
      Btree_Addr  : File_Offset;
      Snod_Addr   : File_Offset;
      Heap_Addr   : File_Offset;
      Heap_Seg    : File_Offset;
      Heap_Seg_Len : Natural;
      Dset_Addr   : File_Offset;
      Data_Addr   : File_Offset;
      Data_Size   : Unsigned_64;
      Eof_At      : File_Offset;
      Meta_End    : File_Offset;
   end record;

   --  Validate the request and compute every address: root header,
   --  B-tree, SNOD, heap, dataset header, then the value. Name_Len
   --  counts name bytes without the terminator (1 .. 256). Dims holds
   --  Rank current sizes. D_Class is 0 (fixed-point) or 1 (float);
   --  D_Flags is the order byte (signed/unsigned/float LE).
   --  Data_Len must equal the exact product; anything else is a
   --  caller error, never a truncated file.
   procedure Plan_Dataset_File
     (Name_Len : Natural;
      Rank     : Natural;
      Dims     : Dim_Array;
      D_Class  : Unsigned_8;
      D_Flags  : Unsigned_8;
      D_Size   : Natural;
      Data_Len : Unsigned_64;
      Layout   : out File_Layout;
      Error    : out Error_Kind)
   with
     Pre => Rank in 1 .. Max_Dims
       and then D_Size in 1 | 2 | 4 | 8;

   --  Encode a version-2 superblock (offsets/lengths 8) with the end
   --  of file and root header addresses. Needs 48 bytes.
   procedure Encode_Superblock
     (Buf    : in out Byte_Buffer;
      Last   : in out Natural;
      Eof_At : File_Offset;
      Root_At : File_Offset;
      Error  : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Encode a version-1 group header (prefix plus one symbol-table
   --  message). Needs 40 bytes.
   procedure Encode_Group_Header
     (Buf        : in out Byte_Buffer;
      Last       : in out Natural;
      Btree_Addr : File_Offset;
      Heap_Addr  : File_Offset;
      Error      : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Encode one version-1 group B-tree leaf (TREE, one link):
   --  key 0, the SNOD child, and the name-heap offset key. Readers
   --  load the K=16 internal-node size (544 bytes), so the node is
   --  emitted at that size with the entry first and zeros after
   --  (unused entries are undefined per the spec).
   --  Needs 544 bytes.
   procedure Encode_Btree_1
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Snod_Addr : File_Offset;
      Name_Off : Unsigned_64;
      Error    : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Encode one version-1 SNOD node (one valid link entry, cache
   --  type none, remaining entries zero). Needs 328 bytes.
   procedure Encode_Snod_1
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Name_Off : Unsigned_64;
      Hdr_Addr : File_Offset;
      Error    : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Encode a local heap (header plus data segment): 8 zero bytes,
   --  the NUL-terminated name, zero padding. No free space, so the
   --  free-list head is the undefined address (spec-sanctioned).
   --  Needs 32 + 8 + padded name bytes.
   procedure Encode_Heap
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Name     : String;
      Seg_Addr : File_Offset;
      Error    : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Name'Length in 1 .. 256
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Encode one version-1 dataset header (dataspace without maxima,
   --  datatype, contiguous layout v3) with the data address and size.
   procedure Encode_Dataset_Header
     (Buf       : in out Byte_Buffer;
      Last      : in out Natural;
      Rank      : Natural;
      Dims      : Dim_Array;
      D_Class   : Unsigned_8;
      D_Flags   : Unsigned_8;
      D_Size    : Natural;
      Data_Addr : File_Offset;
      Data_Size : Unsigned_64;
      Error     : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Rank in 1 .. Max_Dims
       and then D_Size in 1 | 2 | 4 | 8
       and then Buf'Last <= Buffer_Index'Last - 16_384;

end Hd5_Spot.Writer;
