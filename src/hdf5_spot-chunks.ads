--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Streaming chunk cursor: resolves a chunked dataset's index into
--  chunk entries without materialising the whole chunk map. Supports
--  the v1 B-tree (any depth), Single Chunk, Implicit, Fixed Array
--  (paged or not), Extensible Array (index block / super block /
--  paged data blocks) and the v2 B-tree chunk index (types 10/11).
--
--  Next_Chunk yields defined chunks in row-major index order; holes
--  are skipped and the caller supplies fill values for the gap.
--  Find_Chunk resolves one linear chunk index (random access).
--  TP: this unit is SPARK_Mode Off because it performs file I/O and
--  keeps caches; every metadata parser it calls is SPARK-On.

pragma SPARK_Mode (Off);

with Hdf5_Spot.Stream_File;
with Hdf5_Spot.Dataset;
with Hdf5_Spot.V2_Btree;
with Hdf5_Spot.Fixed_Array;
with Hdf5_Spot.Extensible_Array;
with Hdf5_Spot.V2_Btree;
with Hdf5_Spot.Fixed_Array;
with Hdf5_Spot.Extensible_Array;

package Hdf5_Spot.Chunks is

   Max_Node_Bytes : constant Positive := 65_536;
   Max_Page_Bytes : constant Positive := 65_536;
   Max_Ea_Index_Bytes : constant Positive := 65_536;
   Max_Ea_Super_Bytes : constant Positive := 1_048_576;
   Max_Depth : constant Positive := 64;

   type Cursor is private;

   --  Open the chunk index of View. The index headers are read and
   --  validated here; data blocks/pages are read on demand.
   procedure Open
     (H     : Stream_File.Handle;
      View  : Dataset.Dataset_View;
      S_Off : Natural;
      S_Len : Natural;
      Cur   : out Cursor;
      Error : out Error_Kind);

   --  Next defined chunk in row-major index order. Done is True when
   --  the index is exhausted. Holes are skipped; compare consecutive
   --  Index values to find gaps.
   procedure Next_Chunk
     (Cur   : in out Cursor;
      Index : out Unsigned_64;
      Ent : out Dataset.Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind);

   --  Resolve one linear chunk index. Defined is False for an
   --  unwritten chunk; Index above the dataspace grid is Not_Found.
   procedure Find_Chunk
     (Cur     : in out Cursor;
      Index   : Unsigned_64;
      Ent   : out Dataset.Chunk_Entry;
      Defined : out Boolean;
      Error   : out Error_Kind);

   function Total (Cur : Cursor) return Unsigned_64;

private

   Max_Ea_Super_Blocks : constant Positive := 64;
   Max_Ea_Index_Elements : constant Positive := 255;
   Max_Ea_Direct_Blocks : constant Positive := 510;
   Max_Ea_Super_Addrs : constant Positive := 64;

   type Ea_Count_Array is
     array (Positive range 1 .. Max_Ea_Super_Blocks) of Unsigned_64;

   --  Doubling-table geometry computed by the cursor from the EAHD
   --  creation parameters (SPARK-Off: placement arithmetic only).
   type Ea_Geo is record
      Valid : Boolean;
      Idx_Blk_Elmts : Natural;
      Min_Elmts : Unsigned_64;
      Page_Nelmts : Unsigned_64;
      IBlock_NSblks : Natural;
      NBlk_Addrs : Natural;
      NSblk_Addrs : Natural;
      Sblk_Count : Natural;
      Sblk_NDblks : Ea_Count_Array;
      Sblk_Dblk_Nelmts : Ea_Count_Array;
      Sblk_Start_Idx : Ea_Count_Array;
      Sblk_Start_Dblk : Ea_Count_Array;
   end record;

   type Frame is record
      Addr  : File_Offset;
      Level : Natural;
      NRec  : Natural;
      Pos   : Natural;
      Child_Done : Boolean;
   end record;

   type Frame_Array is array (Positive range 1 .. Max_Depth + 2)
     of Frame;

   type Cursor is record
      H     : Stream_File.Handle;
      View  : Dataset.Dataset_View;
      S_Off : Natural;
      S_Len : Natural;
      Total : Unsigned_64;
      Kind  : Dataset.Chunk_Index_Kind;
      Next_Idx : Unsigned_64;
      Started : Boolean;

      --  v1 B-tree traversal
      V1_Top   : Natural;
      V1_Stack : Frame_Array;
      V1_Node_Addr : File_Offset;
      V1_Node_Valid : Boolean;

      --  v2 B-tree traversal
      BT : V2_Btree.Header;
      Lay : V2_Btree.Layout;
      BT_Top : Natural;
      BT_Stack : Frame_Array;
      BT_Node_Valid : Boolean;

      --  Fixed Array state
      FA : Fixed_Array.Header_Info;
      FA_Paged : Boolean;
      FA_Prefix : Natural;
      FA_Page_Entries : Unsigned_64;
      FA_Size_W : Natural;
      FA_Block_Valid : Boolean;
      FA_Page_Valid : Boolean;
      FA_Page_Idx : Unsigned_64;

      --  Extensible Array state
      EA : Extensible_Array.Header_Info;
      EAG : Ea_Geo;
      EA_Index_Valid : Boolean;
      EA_Super_Valid : Boolean;
      EA_Super_Idx : Natural;

      Node : Byte_Buffer (1 .. Max_Node_Bytes);
      Page : Byte_Buffer (1 .. Max_Page_Bytes);
      Meta : Byte_Buffer (1 .. Max_Ea_Index_Bytes);
      Super : Byte_Buffer (1 .. Max_Ea_Super_Bytes);
   end record;

end Hdf5_Spot.Chunks;
