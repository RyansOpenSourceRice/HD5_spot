--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Version-1 B-tree chunk node parsing (HDF5 layout version 3, or a
--  version-4/5 layout with index type 0). A node is a TREE header
--  (signature, type 1, level, used, left/right sibling addresses)
--  followed by Used entries and one terminator key. Each entry is a
--  chunk key (stored size, filter mask, Rank+1 8-byte offsets; the
--  first Rank are the element origin and the last is reserved) and
--  a child address. Leaves hold chunk data addresses; internal nodes
--  hold child node addresses. No checksum exists in a v1 B-tree
--  node, so structural checks are the only defense.
--
--  Pure unit: the traversal lives in Hdf5_Spot.Chunks.

pragma SPARK_Mode (On);

with Hdf5_Spot.Dataset;

package Hdf5_Spot.V1_Chunk_Tree is

   Max_Node_Bytes : constant Positive := 65_536;
   Max_Depth : constant Positive := 64;

   type Header is record
      Level : Natural;
      Used  : Natural;
      Left  : Unsigned_64;
      Right : Unsigned_64;
   end record;

   function Key_Bytes (Rank : Natural) return Natural is
     (8 + (Rank + 1) * 8)
   with Pre => Rank in 1 .. Dataset.Max_Dims;

   function Entry_Bytes (Rank : Natural; S_Off : Natural) return Natural is
     (Key_Bytes (Rank) + S_Off)
   with Pre => Rank in 1 .. Dataset.Max_Dims and then S_Off in 2 | 4 | 8;

   --  Bytes of a node with Used entries plus the terminator key.
   function Node_Bytes
     (Rank : Natural; S_Off : Natural; Used : Natural) return Natural is
     (24 + Used * Entry_Bytes (Rank, S_Off) + Key_Bytes (Rank))
   with Pre => Rank in 1 .. Dataset.Max_Dims
     and then S_Off in 2 | 4 | 8
     and then Used <= Max_Node_Bytes;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      Hdr   : out Header;
      Error : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + 23 <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Decode entry Index (0-based) of a node that Parse_Header
   --  accepted. Origin gets the first Rank offsets; Reserved_Last
   --  gets the final offset (HDF5 writes zero). Raw.Stored_Size is
   --  the key's stored byte count and Raw.Addr the child address.
   procedure Decode_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Rank     : Natural;
      Index    : Natural;
      Hdr      : Header;
      Raw      : out Dataset.Chunk_Raw;
      Origin   : out Dataset.Dim_Array;
      Reserved_Last : out Unsigned_64;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Rank in 1 .. Dataset.Max_Dims
       and then Index < Hdr.Used
       and then Hdr.Used <= Max_Node_Bytes
       and then Node_Bytes (Rank, S_Off, Hdr.Used) <= Max_Node_Bytes
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Node_Bytes
       and then Pos + Buffer_Index
         (Node_Bytes (Rank, S_Off, Hdr.Used)) - 1 <= Buf'Last;

   --  The terminator key's stored size (0 for a well-formed chunk
   --  tree). Validated against the buffer.
   function Terminator_Size
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      Rank  : Natural;
      Hdr   : Header) return Unsigned_32
   with
     Pre => S_Off in 2 | 4 | 8
       and then Rank in 1 .. Dataset.Max_Dims
       and then Hdr.Used <= Max_Node_Bytes
       and then Node_Bytes (Rank, S_Off, Hdr.Used) <= Max_Node_Bytes
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - Max_Node_Bytes
       and then Pos + Buffer_Index
         (Node_Bytes (Rank, S_Off, Hdr.Used)) - 1 <= Buf'Last;

end Hdf5_Spot.V1_Chunk_Tree;
