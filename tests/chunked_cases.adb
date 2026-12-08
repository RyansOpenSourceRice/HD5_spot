--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;

package body Chunked_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Put_LE16 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_16)
   is
   begin
      Buf (Pos) := Unsigned_8 (V and 16#FF#);
      Buf (Pos + 1) := Unsigned_8 (Shift_Right (V, 8) and 16#FF#);
   end Put_LE16;

   procedure Put_LE32 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_32)
   is
   begin
      Put_LE16 (Buf, Pos, Unsigned_16 (V and 16#FFFF#));
      Put_LE16 (Buf, Pos + 2, Unsigned_16 (Shift_Right (V, 16) and 16#FFFF#));
   end Put_LE32;

   procedure Put_LE64 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_64)
   is
      Q : Buffer_Index := Pos;
   begin
      for I in 0 .. 7 loop
         Buf (Q) := Unsigned_8 ((Shift_Right (V, 8 * I)) and 16#FF#);
         exit when I = 7;
         Q := Q + 1;
      end loop;
   end Put_LE64;

   --  Header: dataspace rank 2 [4,6], int32 LE, chunked v3 layout
   --  (dim 3, btree 5000, chunks 4x6, elem 4).
   procedure Make_Chunked_Header (Hdr : out Byte_Buffer) is
   begin
      Hdr := [others => 0];
      Hdr (1) := 1;
      Put_LE16 (Hdr, 3, 3);
      --  dataspace
      Put_LE16 (Hdr, 17, Msg_Dataspace);
      Put_LE16 (Hdr, 19, 24);
      Hdr (25) := 1;
      Hdr (26) := 2;
      Put_LE64 (Hdr, 33, 4);
      Put_LE64 (Hdr, 41, 6);
      --  datatype
      Put_LE16 (Hdr, 49, Msg_Datatype);
      Put_LE16 (Hdr, 51, 8);
      Hdr (57) := 16#10#;
      Hdr (58) := 0;
      Put_LE32 (Hdr, 61, 4);
      --  chunked layout v3, M_Size 24 (padded)
      Put_LE16 (Hdr, 65, Msg_Data_Layout);
      Put_LE16 (Hdr, 67, 24);
      Hdr (73) := 3;
      Hdr (74) := Layout_Chunked;
      Hdr (75) := 3;
      Put_LE64 (Hdr, 76, 5000);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 6);
      Put_LE32 (Hdr, 92, 4);
   end Make_Chunked_Header;

   --  One v1 chunk B-tree node: single entry, size 96, mask 0,
   --  offsets [0,0,0], child 4016, terminator size 0.
   procedure Make_Single_Node (Node : out Byte_Buffer) is
   begin
      Node := [others => 0];
      Node (1) := Character'Pos ('T');
      Node (2) := Character'Pos ('R');
      Node (3) := Character'Pos ('E');
      Node (4) := Character'Pos ('E');
      Node (5) := 1;
      Node (6) := 0;
      Put_LE16 (Node, 7, 1);
      for I in 9 .. 24 loop
         Node (Buffer_Index (I)) := 16#FF#;
      end loop;
      Put_LE32 (Node, 25, 96);
      Put_LE32 (Node, 29, 0);
      Put_LE64 (Node, 33, 0);
      Put_LE64 (Node, 41, 0);
      Put_LE64 (Node, 49, 0);
      Put_LE64 (Node, 57, 4016);
      Put_LE32 (Node, 65, 0);
   end Make_Single_Node;

   --  Four-entry v1 chunk B-tree node: 8x8 dataset, 4x4 chunks,
   --  size 64 each, origins (0,0),(0,4),(4,0),(4,4), children
   --  4016/4080/4144/4208, terminator 0. Buffer is 8 KiB to meet
   --  the Parse_Chunk_Node precondition.
   procedure Make_Multi_Node (Node : out Byte_Buffer) is
      P : Buffer_Index;
   begin
      Node := [others => 0];
      Node (1) := Character'Pos ('T');
      Node (2) := Character'Pos ('R');
      Node (3) := Character'Pos ('E');
      Node (4) := Character'Pos ('E');
      Node (5) := 1;
      Node (6) := 0;
      Put_LE16 (Node, 7, 4);
      for I in 9 .. 24 loop
         Node (Buffer_Index (I)) := 16#FF#;
      end loop;
      P := 25;
      declare
         Origins : array (1 .. 4, 1 .. 2) of Unsigned_64 :=
           ((0, 0), (0, 4), (4, 0), (4, 4));
         Addrs   : array (1 .. 4) of Unsigned_64 :=
           (4016, 4080, 4144, 4208);
      begin
         for K in 1 .. 4 loop
            Put_LE32 (Node, P, 64);
            Put_LE32 (Node, P + 4, 0);
            Put_LE64 (Node, P + 8, Origins (K, 1));
            Put_LE64 (Node, P + 16, Origins (K, 2));
            Put_LE64 (Node, P + 24, 0);
            Put_LE64 (Node, P + 32, Addrs (K));
            P := P + 40;
         end loop;
      end;
      Put_LE32 (Node, P, 0);
   end Make_Multi_Node;

   procedure Test_Chunked_Layout (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "chunked layout parses, got " & Error'Image);
      Assert (View.Is_Chunked, "is chunked");
      Assert (View.Rank = 2, "rank 2");
      Assert (View.Dims (1) = 4 and then View.Dims (2) = 6, "dims 4x6");
      Assert (View.Data_Size = 96, "96 bytes");
      Assert (View.Data_Offset = 0, "unresolved until B-tree");
      Assert (View.Chunk_Btree = 5000, "btree 5000");
      Assert (View.Chunk_Dims (1) = 4
        and then View.Chunk_Dims (2) = 6, "chunks 4x6");
   end Test_Chunked_Layout;

   procedure Test_Single_Chunk_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 512);
      Addr : File_Offset;
      Error : Error_Kind;
   begin
      Make_Single_Node (Node);
      Parse_Single_Chunk_Node
        (Node, Node'First, 8, 2, 96, Addr, Error);
      Assert (Error = None, "node parses, got " & Error'Image);
      Assert (Addr = 4016, "chunk at 4016");
   end Test_Single_Chunk_Node;

   procedure Test_Multi_Chunk_Layout (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      --  Dataset 8x8 with 4x4 chunks: exact division, 4 chunks.
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 8);
      Put_LE64 (Hdr, 41, 8);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "multi layout parses, got " & Error'Image);
      Assert (View.Is_Chunked, "is chunked");
      Assert (View.Data_Size = 256, "256 bytes");
      Assert (View.Chunk_Btree = 5000, "btree kept");
   end Test_Multi_Chunk_Layout;

   procedure Test_Multi_Chunk_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr  : Byte_Buffer (1 .. 128);
      Node : Byte_Buffer (1 .. 8_192);
      View : Dataset_View;
      Plan : Chunk_Plan;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 8);
      Put_LE64 (Hdr, 41, 8);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "locate for node test");
      Make_Multi_Node (Node);
      Parse_Chunk_Node (Node, Node'First, 8, View, Plan, Error);
      Assert (Error = None, "node parses, got " & Error'Image);
      Assert (Plan.Count = 4, "4 chunks");
      Assert (Plan.Chunk_Bytes = 64, "64 bytes per chunk");
      Assert (Plan.Entries (1).Addr = 4016, "chunk 0 at 4016");
      Assert (Plan.Entries (2).Addr = 4080, "chunk 1 at 4080");
      Assert (Plan.Entries (3).Addr = 4144, "chunk 2 at 4144");
      Assert (Plan.Entries (4).Addr = 4208, "chunk 3 at 4208");
      Assert (Plan.Entries (2).Origin (2) = 4, "origin (0,4)");
      Assert (Plan.Entries (3).Origin (1) = 4, "origin (4,0)");
   end Test_Multi_Chunk_Node;

   procedure Test_Partial_Edge_Refused (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      --  10x10 with 4x4 chunks leaves a partial edge: Unsupported.
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 10);
      Put_LE64 (Hdr, 41, 10);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = Unsupported, "partial edge refused");
   end Test_Partial_Edge_Refused;

   procedure Test_Filtered_Refused (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 256);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      --  Append a filter pipeline message (type 0x000B).
      Put_LE16 (Hdr, 97, Msg_Filter_Pipeline);
      Put_LE16 (Hdr, 99, 8);
      Put_LE16 (Hdr, 3, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = Unsupported, "filtered refused");
   end Test_Filtered_Refused;

   Chunk_Layout_Case : aliased Runner.Test_Case;
   Chunk_Node_Case   : aliased Runner.Test_Case;
   Chunk_Multi_Case  : aliased Runner.Test_Case;
   Chunk_MNode_Case  : aliased Runner.Test_Case;
   Chunk_Part_Case   : aliased Runner.Test_Case;
   Chunk_Filt_Case   : aliased Runner.Test_Case;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      Runner.Create (Chunk_Layout_Case, "chunked layout",
        Test_Chunked_Layout'Access);
      Runner.Create (Chunk_Node_Case, "single chunk node",
        Test_Single_Chunk_Node'Access);
      Runner.Create (Chunk_Multi_Case, "multi-chunk layout",
        Test_Multi_Chunk_Layout'Access);
      Runner.Create (Chunk_MNode_Case, "multi-chunk node",
        Test_Multi_Chunk_Node'Access);
      Runner.Create (Chunk_Part_Case, "partial edge refused",
        Test_Partial_Edge_Refused'Access);
      Runner.Create (Chunk_Filt_Case, "filtered refused",
        Test_Filtered_Refused'Access);
      S.Add_Test (Chunk_Layout_Case'Access);
      S.Add_Test (Chunk_Node_Case'Access);
      S.Add_Test (Chunk_Multi_Case'Access);
      S.Add_Test (Chunk_MNode_Case'Access);
      S.Add_Test (Chunk_Part_Case'Access);
      S.Add_Test (Chunk_Filt_Case'Access);
      return S;
   end Suite;

end Chunked_Cases;
