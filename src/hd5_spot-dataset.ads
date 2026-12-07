--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Dataset locator, Phase 1: walks a version-1 object header chunk,
--  extracts the dataspace (dimensions), datatype (class/size/order)
--  and data-layout (contiguous address/size) messages, and plans the
--  streaming reads that fetch the raw elements. Chunked, compact and
--  filtered layouts report Unsupported (see SPECIFICATION).

pragma SPARK_Mode (On);

package Hd5_Spot.Dataset is

   Max_Dims : constant Positive := 8;

   type Dim_Array is array (Positive range 1 .. Max_Dims) of Unsigned_64;

   type Datatype_Info is record
      Class_Code : Unsigned_8;
      Elem_Size  : Positive;
      Big_Endian : Boolean;
   end record;

   type Dataset_View is record
      Rank        : Natural;
      Dims        : Dim_Array;
      Total_Elems : Unsigned_64;
      Datatype    : Datatype_Info;
      Data_Offset : File_Offset;
      Data_Size   : Unsigned_64;
   end record;

   function Valid_Datatype (D : Datatype_Info) return Boolean is
     ((D.Class_Code = Class_Fixed_Point
       or else D.Class_Code = Class_Floating)
      and then D.Elem_Size in 1 | 2 | 4 | 8
      and then not D.Big_Endian)
   with Inline;

   --  Walk the messages of one version-1 object header held in Buf.
   --  Hdr_Pos points at the header version byte. Only contiguous
   --  layouts of LE integer/float datasets are accepted; anything
   --  else yields Unsupported (never a raise, never a misread).
   --  The Buf'Last bound keeps every cursor step provably inside
   --  Buffer_Index (header chunks are kilobytes in practice).
   procedure Locate
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      View    : out Dataset_View;
      Error   : out Error_Kind)
   with
     Pre => Hdr_Pos >= Buf'First
       and then Hdr_Pos + 127 <= Buf'Last + 1
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Streaming plan: split [Offset, Offset + Size) into caller-sized
   --  chunks. Yields the next (At, Len) segment; Done when the range
   --  is exhausted. Pure cursor math, no I/O, no allocation.
   type Read_Cursor is record
      Next_At   : File_Offset;
      Remaining : Unsigned_64;
   end record;

   function Start_Reads
     (Offset : File_Offset; Size : Unsigned_64) return Read_Cursor is
     ((Next_At => Offset, Remaining => Size))
   with Inline;

   function Is_Done (Cur : Read_Cursor) return Boolean is
     (Cur.Remaining = 0)
   with Inline;

   procedure Next_Segment
     (Cur     : in out Read_Cursor;
      Want    : Natural;
      Seg_Offset : out File_Offset;
      Len     : out Natural;
      Error   : out Error_Kind)
   with
     Pre  => Want in 1 .. Max_Read_Chunk,
     Post => (if Error = None then Len in 1 .. Want);

end Hd5_Spot.Dataset;
