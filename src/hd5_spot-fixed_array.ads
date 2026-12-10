--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Fixed Array chunk index (HDF5 layout message versions 4/5, index
--  type 3): the FAHD header and FADB data block, with the filtered
--  or unfiltered entry forms. Only single-page (unpaged) arrays of
--  at most Dataset.Max_Chunks entries are accepted; larger arrays
--  need data-block pages and are Unsupported. Every entry must be
--  allocated (an undefined address would be a fill-value chunk).
--
--  Layouts per the HDF5 File Format Specification VII.C (see
--  DESIGN.md References).

pragma SPARK_Mode (On);

with Hd5_Spot.Dataset;

package Hd5_Spot.Fixed_Array is

   Max_Header_Bytes : constant Positive := 64;
   Max_Block_Bytes  : constant Positive := 16_384;

   type Header_Info is record
      Client      : Unsigned_8;
      Entry_Size  : Natural;
      Page_Bits   : Natural;
      Max_Entries : Natural;
      Data_Addr   : File_Offset;
   end record;

   function Header_Bytes (S_Off, S_Len : Natural) return Natural is
     (12 + S_Off + S_Len)
   with Pre => S_Off in 2 | 4 | 8 and then S_Len in 2 | 4 | 8;

   function Block_Bytes
     (S_Off : Natural; Entries : Natural; Entry_Size : Natural)
      return Natural is
     (10 + S_Off + Entries * Entry_Size)
   with Pre => S_Off in 2 | 4 | 8
     and then Entries in 1 .. Dataset.Max_Chunks
     and then Entry_Size in 1 .. 32;

   --  Parse FAHD at Buf (Pos .. Pos + Header_Bytes - 1).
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

   --  Parse FADB at Buf (Pos ..). View supplies the dataset grid and
   --  logical chunk size; Info supplies the entry shape.
   procedure Parse_Block
     (Buf            : Byte_Buffer;
      Pos            : Buffer_Index;
      S_Off          : Natural;
      Layout_Version : Natural;
      Info           : Header_Info;
      View           : Dataset.Dataset_View;
      Plan           : out Dataset.Chunk_Plan;
      Error          : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Layout_Version in 4 | 5
       and then Info.Max_Entries in 1 .. Dataset.Max_Chunks
       and then Info.Entry_Size in 1 .. 32
       and then View.Is_Chunked
       and then View.Rank in 1 .. Dataset.Max_Dims
       and then View.Chunk_Count in 1 .. Dataset.Max_Chunks
       and then View.Chunk_Bytes in 1 .. Unsigned_64 (Unsigned_32'Last)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index
         (Block_Bytes (S_Off, Info.Max_Entries, Info.Entry_Size)) - 1
         <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

end Hd5_Spot.Fixed_Array;
