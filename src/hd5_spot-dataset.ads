--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Dataset locator: walks a version-1 object header chunk, extracts
--  the dataspace (dimensions), datatype (class/size/order) and
--  data-layout messages, and plans the streaming reads that fetch the
--  raw elements. Contiguous layouts resolve directly; chunked v3
--  layouts (B-tree v1, single leaf node, exact division, at most
--  Max_Chunks chunks) resolve via Parse_Chunk_Node (single chunks
--  also via Parse_Single_Chunk_Node). Supported filters are shuffle
--  and deflate (single or shuffle+deflate, mask zero); partial-edge,
--  over-cap, compact and other filtered layouts report Unsupported
--  (see SPECIFICATION).

pragma SPARK_Mode (On);

package Hd5_Spot.Dataset is

   Max_Dims : constant Positive := 8;

   type Dim_Array is array (Positive range 1 .. Max_Dims) of Unsigned_64;

   type Datatype_Info is record
      Class_Code : Unsigned_8;
      Elem_Size  : Positive;
      Big_Endian : Boolean;
   end record;

   Max_Chunks : constant Positive := 64;
   --  v0.6.1 bound: one leaf B-tree node holds at most this many
   --  unfiltered chunks. Larger chunk counts report Unsupported.

   type Chunk_Entry is record
      Origin      : Dim_Array;
      Addr        : File_Offset;
      Stored_Size : Unsigned_32;
   end record;

   type Chunk_Array is
     array (Positive range 1 .. Max_Chunks) of Chunk_Entry;

   type Chunk_Plan is record
      Count       : Natural;
      Entries     : Chunk_Array;
      Chunk_Bytes : Unsigned_64;
   end record;

   --  How a chunked layout locates its chunks. Version-3 layouts use
   --  the v1 B-tree leaf; version-4/5 layouts use one of the modern
   --  indexes. Single and Fixed Array are supported; the remaining
   --  index types (implicit, extensible array, v2 B-tree) are
   --  Unsupported and never produce a view.
   type Chunk_Index_Kind is
     (Index_None,
      Index_V1_Btree,
      Index_Single,
      Index_Fixed_Array);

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
      Is_Filtered : Boolean;
      Has_Shuffle : Boolean;
      Has_Deflate : Boolean;
      Chunk_Index : Chunk_Index_Kind;
      Index_Addr  : File_Offset;
      Index_Page_Bits : Natural;
      Chunk_Count : Natural;
      Chunk_Bytes : Unsigned_64;
      Single_Stored : Unsigned_32;
      Layout_Version : Natural;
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
   --  layouts with chunk dims dividing the dataset dims exactly (at
   --  most Max_Chunks chunks) set Is_Chunked with
   --  Chunk_Btree/Chunk_Dims for a later B-tree read (Data_Offset
   --  stays 0 until Resolve). Filter pipeline messages carrying only
   --  shuffle and/or deflate set Is_Filtered/Has_Shuffle/Has_Deflate;
   --  any other filter yields Unsupported (never a raise, never a
   --  misread).
   --  Dataspace dimensions are length-sized (all current sizes, then
   --  all maxima when the flag is set); permutation indices are
   --  Unsupported. The chunk should span the header block; the walk
   --  stops with Truncated if a message is not fully inside.
   --  Messages above 1 KiB are Unsupported (the supported attribute
   --  subset stays far below that; larger messages belong to
   --  out-of-scope features and are refused rather than skipped).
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
       and then Buf'Last <= Buffer_Index'Last - 70_000;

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

   --  Parse one filter pipeline message body (type 0x000B, version 1)
   --  at Msg_Pos with body length Msg_Size. Accepts only shuffle
   --  (ID 2) and deflate (ID 1), in order shuffle then deflate, each
   --  at most once, flags 0 or 1, names empty or the standard
   --  "shuffle"/"deflate" NUL strings, deflate level 0 .. 9,
   --  shuffle element size equal to Elem_Size. Anything else is
   --  Unsupported (never a misread). Buf must hold the whole header
   --  chunk; the caller guarantees Msg_Pos + Msg_Size fits.
   procedure Parse_Filter_Pipeline
     (Buf         : Byte_Buffer;
      Msg_Pos     : Buffer_Index;
      Msg_Size    : Natural;
      Elem_Size   : Natural;
      Has_Shuffle : out Boolean;
      Has_Deflate : out Boolean;
      Error       : out Error_Kind)
   with
     Pre => Elem_Size in 1 | 2 | 4 | 8
       and then Msg_Pos >= Buf'First
       and then Msg_Size in 8 .. 120
       and then Msg_Pos + Buffer_Index (Msg_Size) <= Buf'Last + 1
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Parse one version-1 chunk B-tree leaf node (type 1, level 0)
   --  held in Buf at Node_Pos into a validated chunk map. Accepts 1
   --  .. Max_Chunks entries with filter mask zero, origins aligned to
   --  the chunk grid and inside the dataset dims (last offset zero),
   --  defined non-overlapping children in sorted order, and a
   --  zero-sized terminator key. Unfiltered chunks require stored
   --  size equal to Chunk_Bytes; filtered chunks (shuffle/deflate)
   --  store Stored_Size per entry (1 .. Max_Stored_Chunk) with logical
   --  Chunk_Bytes capped at Max_Read_Chunk for bounded decompression.
   --  Deeper trees, partial edges, skipped/masked or unknown filters
   --  yield Unsupported (never a misread). Buf must hold an 8 KiB node
   --  prefix (Groups reads that much); the parser runtime-checks
   --  that the Used entries fit.
   procedure Parse_Chunk_Node
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      S_Off    : Natural;
      View     : Dataset_View;
      Plan     : out Chunk_Plan;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then View.Is_Chunked
       and then View.Rank in 1 .. Max_Dims
       and then Node_Pos >= Buf'First
       and then Node_Pos + 8_191 <= Buf'Last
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
