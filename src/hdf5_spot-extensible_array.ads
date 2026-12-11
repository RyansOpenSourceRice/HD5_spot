--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Extensible Array chunk index byte-level decoding (HDF5 layout
--  message versions 4/5, index type 4): the EAHD header, EAIB index
--  block, EASB super block, EADB data block, and filtered or
--  unfiltered entries. Used for a chunked dataset with one unlimited
--  dimension.
--
--  Only byte-level validation lives here (signatures, versions,
--  field widths, checksums). Element placement, the doubling-table
--  geometry, skipping of uninitialized pages, and block-size
--  arithmetic live in the SPARK-Off Hdf5_Spot.Chunks cursor, which is
--  the only consumer and already owns the streaming traversal. This
--  mirrors the Hdf5_Spot.Dense split (pure parsers, SPARK-Off cursor).
--
--  Layouts per the HDF5 File Format Specification VII.D.

pragma SPARK_Mode (On);

with Hdf5_Spot.Dataset;

package Hdf5_Spot.Extensible_Array is

   Max_Header_Bytes : constant Positive := 96;

   --  Metadata block buffer bound (resource bound, not a count cap).
   Max_Block_Bytes : constant Positive := 65_536;

   Max_Nelmts_Bits : constant Natural := 32;
   Max_Page_Bits : constant Natural := 20;

   type Header_Info is record
      Client      : Unsigned_8;
      Raw_Elmt_Size : Natural;
      Max_Nelmts_Bits : Natural;
      Idx_Blk_Elmts : Natural;
      Data_Blk_Min_Elmts : Natural;
      Sup_Blk_Min_Data_Ptrs : Natural;
      Max_Dblk_Page_Nelmts_Bits : Natural;
      Idx_Blk_Addr : File_Offset;
   end record;

   function Header_Bytes (S_Off, S_Len : Natural) return Natural is
     (12 + 6 * S_Len + S_Off + 4)
   with Pre => S_Off in 2 | 4 | 8 and then S_Len in 2 | 4 | 8;

   --  Block-offset field width: max(1, ceil(max_nelmts_bits / 8)).
   function Block_Offset_Bytes (Max_Bits : Natural) return Natural is
     (if Max_Bits = 0 then 1
      else Max_Bits / 8 + (if Max_Bits mod 8 = 0 then 0 else 1))
   with Pre => Max_Bits <= 64;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header_Info;
      Error : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Header_Bytes (S_Off, S_Len)) - 1
         <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Verify an EAIB of Size bytes: signature, version, client,
   --  header address, and checksum. The caller computes Size from the
   --  header geometry.
   procedure Parse_Index_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Client <= 1
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Block_Bytes
       and then Size in 10 + S_Off .. Max_Block_Bytes
       and then Buf'Last <= Buffer_Index'Last - 16_384
       and then Pos + Buffer_Index (Size) - 1 <= Buf'Last;

   --  Verify an EASB of Size bytes.
   procedure Parse_Super_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Client <= 1
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Block_Bytes
       and then Size in 10 + S_Off .. Max_Block_Bytes
       and then Buf'Last <= Buffer_Index'Last - 16_384
       and then Pos + Buffer_Index (Size) - 1 <= Buf'Last;

   --  Verify an EADB. For a paged block the caller passes Prefix + 4
   --  (the prefix checksum); for an un-paged block, the whole block
   --  size. Block_Offset receives the stored offset field.
   procedure Parse_Data_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Paged    : Boolean;
      BO_Width : Natural;
      Block_Offset : out Unsigned_64;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Client <= 1
       and then BO_Width in 1 .. 8
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Block_Bytes
       and then Size in 10 + S_Off + BO_Width .. Max_Block_Bytes
       and then Buf'Last <= Buffer_Index'Last - 16_384
       and then Pos + Buffer_Index (Size) - 1 <= Buf'Last;

   --  Decode one raw entry (filtered or unfiltered) at Pos.
   procedure Parse_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Raw_Size : Natural;
      Filtered : Boolean;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Raw_Size in 1 .. 32
       and then Raw_Size >= S_Off
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (S_Off) - 1 <= Buf'Last
       and then Pos + Buffer_Index (Raw_Size) - 1 <= Buf'Last;

end Hdf5_Spot.Extensible_Array;
