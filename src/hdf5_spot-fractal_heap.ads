--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Fractal heap header, heap ID, direct-block, and indirect-block
--  parsing (HDF5 File Format Specification III.G). Supports every
--  unfiltered heap form: tiny IDs, managed IDs, and huge IDs (direct
--  and indirect). The doubling table is honoured for nested indirect
--  blocks, so a heap is not limited to one level of direct blocks.
--
--  This unit is pure: it parses caller-supplied bytes and computes
--  linear-address mappings. Reading the blocks belongs to the
--  orchestration layer (Groups/Dense).

pragma SPARK_Mode (On);

package Hdf5_Spot.Fractal_Heap is

   --  A 1-byte "Maximum Heap Size" field gives at most 255 address
   --  bits, and a row represents at least one byte, so 260 rows is a
   --  safe structural bound derived from the format.
   Max_Rows : constant Positive := 260;

   --  Heap IDs larger than this are filtered forms or corrupt; the
   --  unfiltered direct huge form is 1 + 8 + 8 = 17 bytes, and
   --  HDF5 pads to 18/29 for other variants.
   Max_Id_Len : constant Positive := 64;

   --  HDF5's managed direct blocks never exceed 64 KiB; the cap keeps
   --  every block read in a fixed buffer.
   Max_Block_Bytes : constant Positive := 65_536;

   type Header is record
      Id_Len       : Natural;
      Filter_Len   : Natural;
      Flags        : Unsigned_8;
      Max_Managed  : Unsigned_64;
      Huge_Btree   : Unsigned_64;
      Num_Managed  : Unsigned_64;
      Num_Huge     : Unsigned_64;
      Num_Tiny     : Unsigned_64;
      Width        : Natural;
      Start_Size   : Unsigned_64;
      Max_Direct   : Unsigned_64;
      Max_Bits     : Natural;
      Root_Addr    : Unsigned_64;
      Root_Rows    : Natural;
   end record;

   function Valid (H : Header) return Boolean is
     (H.Id_Len in 1 .. Max_Id_Len
      and then H.Width in 1 .. 1024
      and then H.Start_Size >= 1
      and then H.Max_Direct >= H.Start_Size
      and then H.Max_Bits in 1 .. 64
      and then H.Root_Rows <= Max_Rows);

   type Id_Kind is (Managed, Tiny, Huge_Direct, Huge_Indirect);

   --  Size of the FRHP header including the optional filter fields.
   function Header_Bytes
     (Filter_Len : Natural; S_Len : Natural) return Natural is
     (146 + (if Filter_Len > 0 then S_Len + 4 + Filter_Len else 0))
   with
     Pre => S_Len in 2 | 4 | 8 and then Filter_Len <= 65_536;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header;
      Error : out Error_Kind)
   with
     Post => (if Error = None then Valid (Info)),
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Header_Bytes (0, S_Len)) - 1
         <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Bytes used by the block-offset field: ceil (Max_Bits / 8).
   function Offset_Width (Info : Header) return Natural is
     ((Info.Max_Bits + 7) / 8)
   with Pre => Valid (Info);

   function Direct_Header_Bytes
     (Info : Header; S_Off : Natural) return Natural is
     (5 + S_Off + Offset_Width (Info)
      + (if (Info.Flags and 16#02#) /= 0 then 4 else 0))
   with
     Pre => Valid (Info)
       and then S_Off in 2 | 4 | 8
       and then Offset_Width (Info) in 1 .. 8;

   function Max_Direct_Rows (Info : Header) return Natural
   with Pre => Valid (Info);

   --  Size represented by one block in Row (0-based) of the table.
   function Row_Size (Info : Header; Row : Natural) return Unsigned_64
   with Pre => Valid (Info) and then Row <= Max_Rows;

   --  Linear offset of the first block in Row, relative to the block.
   function Row_Base (Info : Header; Row : Natural) return Unsigned_64
   with Pre => Valid (Info) and then Row <= Max_Rows;

   --  Number of rows needed for an indirect block representing Size.
   function Rows_For_Size
     (Info : Header; Size : Unsigned_64) return Natural
   with Pre => Valid (Info) and then Size >= 1;

   --  Locate the child block that contains linear offset Off inside
   --  an indirect block whose own region starts at Block_Base.
   procedure Child_For_Offset
     (Info        : Header;
      Off         : Unsigned_64;
      Block_Base  : Unsigned_64;
      Rows        : Natural;
      Row         : out Natural;
      Col         : out Natural;
      Is_Direct   : out Boolean;
      Child_Base  : out Unsigned_64;
      Child_Size  : out Unsigned_64;
      Error       : out Error_Kind)
   with Pre => Valid (Info) and then Rows <= Max_Rows and then Rows >= 1;

   --  Number of direct and indirect child entries in an indirect
   --  block with Rows rows.
   procedure Child_Counts
     (Info     : Header;
      Rows     : Natural;
      Direct_N : out Natural;
      Indir_N  : out Natural;
      Error    : out Error_Kind)
   with Pre => Valid (Info) and then Rows <= Max_Rows;

   function Indirect_Header_Bytes
     (Info : Header; Rows : Natural; S_Off : Natural) return Natural
   with
     Pre => Valid (Info)
       and then S_Off in 2 | 4 | 8
       and then Rows <= Max_Rows,
     Post => Indirect_Header_Bytes'Result >= 13;

   --  Parse FHDB and verify its checksum. The checksum covers the
   --  whole block (object data and free space included) with the
   --  four checksum bytes themselves treated as zero, matching
   --  libhdf5. Buf is modified only to zero and restore that field.
   procedure Parse_Direct_Block
     (Buf        : in out Byte_Buffer;
      Pos        : Buffer_Index;
      Info       : Header;
      S_Off      : Natural;
      Heap_Addr  : File_Offset;
      Block_Off  : Unsigned_64;
      Block_Size : Natural;
      Data_At    : out Buffer_Index;
      Error      : out Error_Kind)
   with
     Pre => Valid (Info)
       and then S_Off in 2 | 4 | 8
       and then Offset_Width (Info) in 1 .. 8
       and then Pos >= Buf'First
       and then Buf'Last >= 64
       and then Pos <= Buf'Last - 32
       and then Block_Size in 1 .. Buf'Length
       and then Block_Size <= Max_Block_Bytes
       and then Pos + Buffer_Index (Block_Size) - 1 <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   procedure Parse_Indirect_Block
     (Buf       : Byte_Buffer;
      Pos       : Buffer_Index;
      Info      : Header;
      S_Off     : Natural;
      Heap_Addr : File_Offset;
      Block_Off : Unsigned_64;
      Rows      : Natural;
      Direct_N  : out Natural;
      Indir_N   : out Natural;
      Children_At : out Buffer_Index;
      Error     : out Error_Kind)
   with
     Pre => Valid (Info)
       and then S_Off in 2 | 4 | 8
       and then Offset_Width (Info) in 1 .. 8
       and then Rows <= Max_Rows
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Block_Bytes - 1
       and then Indirect_Header_Bytes (Info, Rows, S_Off)
         <= Max_Block_Bytes + 1
       and then Pos + Buffer_Index
         (Indirect_Header_Bytes (Info, Rows, S_Off)) - 1 <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Upper bound used only to keep the callers' proof obligations
   --  small; every caller checks the real count from the header.
   Indirect_Count_Max : constant Natural := Max_Rows * 1024;

   function Indirect_Child
     (Buf         : Byte_Buffer;
      Children_At : Buffer_Index;
      Direct_N    : Natural;
      Index       : Natural;
      S_Off       : Natural) return Unsigned_64
   with
     Pre => S_Off in 2 | 4 | 8
       and then Children_At >= Buf'First
       and then Direct_N <= Indirect_Count_Max
       and then Index <= 2 * Indirect_Count_Max
       and then Children_At <= Buffer_Index'Last - 8_000_000
       and then Children_At + Buffer_Index
         ((Index + 1) * S_Off) - 1 <= Buf'Last;

   --  Decode one heap ID. For Managed, Off/Len are the object's
   --  linear offset and stored length. For Tiny, Data_At is the
   --  position of the embedded object inside Id and Len its length.
   --  For Huge_Direct, Off is the file address and Len the length.
   --  For Huge_Indirect, Off is the v2 B-tree key.
   procedure Decode_Id
     (Id     : Byte_Buffer;
      Info   : Header;
      S_Off  : Natural;
      S_Len  : Natural;
      Kind   : out Id_Kind;
      Off    : out Unsigned_64;
      Len    : out Unsigned_64;
      Data_At : out Buffer_Index;
      Error  : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Id'Length = Info.Id_Len
       and then Info.Max_Bits in 1 .. 64
       and then Info.Max_Direct >= 1
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Id'First <= Buffer_Index'Last - Max_Id_Len;

end Hdf5_Spot.Fractal_Heap;
