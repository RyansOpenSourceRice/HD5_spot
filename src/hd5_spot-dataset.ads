--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Dataset locator: walks a version-1 object header chunk, extracts
--  the dataspace (dimensions), datatype (class/size/order) and
--  data-layout messages, and plans the streaming reads that fetch the
--  raw elements. Contiguous layouts resolve directly; single-chunk
--  unfiltered chunked layouts (v3, B-tree v1) resolve via
--  Parse_Single_Chunk_Node. Multi-chunk, compact and filtered layouts
--  report Unsupported (see SPECIFICATION).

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
      Is_Chunked  : Boolean;
      Chunk_Btree : File_Offset;
      Chunk_Dims  : Dim_Array;
   end record;

   function Valid_Datatype (D : Datatype_Info) return Boolean is
     ((D.Class_Code = Class_Fixed_Point
       or else D.Class_Code = Class_Floating)
      and then D.Elem_Size in 1 | 2 | 4 | 8
      and then not D.Big_Endian)
   with Inline;

   --  Walk the messages of one version-1 object header held in Buf.
   --  Hdr_Pos points at the header version byte (16-byte prefix:
   --  version, reserved, count, refcount, size, reserved). Contiguous
   --  layouts of LE integer/float datasets resolve directly; chunked v3
   --  layouts with chunk dims equal to the dataset dims set Is_Chunked
   --  with Chunk_Btree/Chunk_Dims for a later B-tree read (Data_Offset
   --  stays 0 until Resolve). Anything else yields Unsupported (never
   --  a raise, never a misread). Filter pipeline messages force
   --  Unsupported.
   --  Dataspace dimensions are length-sized (all current sizes, then
   --  all maxima when the flag is set); permutation indices are
   --  Unsupported. The chunk should span the header block; the walk
   --  stops with Truncated if a message is not fully inside.
   --  Messages above 120 bytes are Unsupported (rank ~6 ceiling).
   procedure Locate
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      View    : out Dataset_View;
      Error   : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Hdr_Pos >= Buf'First
       and then Hdr_Pos + 23 <= Buf'Last + 1
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Parse one version-1 chunk B-tree node (type 1, level 0) held
   --  in Buf at Node_Pos. Accepts exactly one used entry with filter
   --  mask zero, all-zero chunk offsets, chunk byte size equal to
   --  Total_Size, and a zero-sized terminator key; returns the single
   --  chunk data address. Multi-entry nodes, filtered chunks, and
   --  short buffers yield Unsupported/Truncated (never a misread).
   procedure Parse_Single_Chunk_Node
     (Buf        : Byte_Buffer;
      Node_Pos   : Buffer_Index;
      S_Off      : Natural;
      Rank       : Natural;
      Total_Size : Unsigned_64;
      Data_Addr  : out File_Offset;
      Error      : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Rank in 1 .. Max_Dims
       and then Node_Pos >= Buf'First
       and then Node_Pos + 191 <= Buf'Last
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
