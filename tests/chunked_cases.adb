--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.V1_Chunk_Tree;
with Hdf5_Spot.Filters;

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
      Assert (View.Index_Addr = 5000, "btree 5000");
      Assert (View.Chunk_Dims (1) = 4
        and then View.Chunk_Dims (2) = 6, "chunks 4x6");
   end Test_Chunked_Layout;

   procedure Test_Single_Chunk_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 512);
      Hdr  : Hdf5_Spot.V1_Chunk_Tree.Header;
      Raw  : Chunk_Raw;
      O    : Dim_Array;
      Last : Unsigned_64;
      Error : Error_Kind;
   begin
      Make_Single_Node (Node);
      Hdf5_Spot.V1_Chunk_Tree.Parse_Header
        (Node, Node'First, 8, Hdr, Error);
      Assert (Error = None, "node header parses, got " & Error'Image);
      Assert (Hdr.Level = 0 and then Hdr.Used = 1, "one leaf entry");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 0, Hdr, Raw, O, Last, Error);
      Assert (Error = None, "node parses, got " & Error'Image);
      Assert (Raw.Addr = 4016, "chunk at 4016");
      Assert (Raw.Stored_Size = 96, "stored 96");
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
      Assert (View.Index_Addr = 5000, "btree kept");
   end Test_Multi_Chunk_Layout;

   procedure Test_Multi_Chunk_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr  : Byte_Buffer (1 .. 128);
      Node : Byte_Buffer (1 .. 8_192);
      View : Dataset_View;
      VH   : Hdf5_Spot.V1_Chunk_Tree.Header;
      Raw  : Chunk_Raw;
      O    : Dim_Array;
      Last : Unsigned_64;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 8);
      Put_LE64 (Hdr, 41, 8);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "locate for node test");
      Assert (View.Chunk_Bytes = 64, "64 bytes per chunk");
      Assert (View.Chunk_Count = 4, "4 chunks");
      Make_Multi_Node (Node);
      Hdf5_Spot.V1_Chunk_Tree.Parse_Header
        (Node, Node'First, 8, VH, Error);
      Assert (Error = None, "node header parses");
      Assert (VH.Used = 4, "4 entries");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 0, VH, Raw, O, Last, Error);
      Assert (Error = None, "entry 0");
      Assert (Raw.Addr = 4016, "chunk 0 at 4016");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 1, VH, Raw, O, Last, Error);
      Assert (Raw.Addr = 4080 and then O (2) = 4, "chunk 1 at 4080");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 2, VH, Raw, O, Last, Error);
      Assert (Raw.Addr = 4144 and then O (1) = 4, "chunk 2 at 4144");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 3, VH, Raw, O, Last, Error);
      Assert (Raw.Addr = 4208, "chunk 3 at 4208");
   end Test_Multi_Chunk_Node;

   procedure Test_Partial_Edge_Accepted (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      --  10x10 with 4x4 chunks leaves a partial edge: accepted, with
      --  a 3x3 chunk grid.
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 10);
      Put_LE64 (Hdr, 41, 10);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "partial edge accepted, got " & Error'Image);
      Assert (View.Chunk_Count = 9, "3x3 chunk grid");
   end Test_Partial_Edge_Accepted;

   --  Append one deflate filter (level 6) at offset 97, bump count to 4.
   procedure Add_Deflate (Hdr : in out Byte_Buffer) is
   begin
      Put_LE16 (Hdr, 97, Msg_Filter_Pipeline);
      Put_LE16 (Hdr, 99, 32);
      Put_LE16 (Hdr, 3, 4);
      Hdr (105) := 1;
      Hdr (106) := 1;
      Put_LE16 (Hdr, 113, 1);
      Put_LE16 (Hdr, 115, 8);
      Put_LE16 (Hdr, 117, 1);
      Put_LE16 (Hdr, 119, 1);
      Hdr (121) := Character'Pos ('d');
      Hdr (122) := Character'Pos ('e');
      Hdr (123) := Character'Pos ('f');
      Hdr (124) := Character'Pos ('l');
      Hdr (125) := Character'Pos ('a');
      Hdr (126) := Character'Pos ('t');
      Hdr (127) := Character'Pos ('e');
      Hdr (128) := 0;
      Put_LE32 (Hdr, 129, 6);
   end Add_Deflate;

   procedure Add_Shuffle_Deflate (Hdr : in out Byte_Buffer) is
   begin
      Put_LE16 (Hdr, 97, Msg_Filter_Pipeline);
      Put_LE16 (Hdr, 99, 56);
      Put_LE16 (Hdr, 3, 4);
      Hdr (105) := 1;
      Hdr (106) := 2;
      --  shuffle
      Put_LE16 (Hdr, 113, 2);
      Put_LE16 (Hdr, 115, 8);
      Put_LE16 (Hdr, 117, 1);
      Put_LE16 (Hdr, 119, 1);
      Hdr (121) := Character'Pos ('s');
      Hdr (122) := Character'Pos ('h');
      Hdr (123) := Character'Pos ('u');
      Hdr (124) := Character'Pos ('f');
      Hdr (125) := Character'Pos ('f');
      Hdr (126) := Character'Pos ('l');
      Hdr (127) := Character'Pos ('e');
      Hdr (128) := 0;
      Put_LE32 (Hdr, 129, 4);
      --  deflate
      Put_LE16 (Hdr, 137, 1);
      Put_LE16 (Hdr, 139, 8);
      Put_LE16 (Hdr, 141, 1);
      Put_LE16 (Hdr, 143, 1);
      Hdr (145) := Character'Pos ('d');
      Hdr (146) := Character'Pos ('e');
      Hdr (147) := Character'Pos ('f');
      Hdr (148) := Character'Pos ('l');
      Hdr (149) := Character'Pos ('a');
      Hdr (150) := Character'Pos ('t');
      Hdr (151) := Character'Pos ('e');
      Hdr (152) := 0;
      Put_LE32 (Hdr, 153, 9);
   end Add_Shuffle_Deflate;

   procedure Test_Filtered_Refused (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 256);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      --  Unknown filter ID 3 must refuse (never misread).
      Make_Chunked_Header (Hdr);
      Add_Deflate (Hdr);
      Put_LE16 (Hdr, 113, 3);
      Hdr (121) := Character'Pos ('x');
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = Unsupported, "unknown filter refused, got " & Error'Image);
   end Test_Filtered_Refused;

   procedure Test_Filter_Deflate (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 256);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      Add_Deflate (Hdr);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "deflate parses, got " & Error'Image);
      Assert (View.Is_Filtered and then View.Has_Deflate, "deflate flagged");
      Assert (not View.Has_Shuffle, "no shuffle");
   end Test_Filter_Deflate;

   procedure Test_Filter_Shuffle_Deflate (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 256);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Chunked_Header (Hdr);
      Add_Shuffle_Deflate (Hdr);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "shuffle+deflate parses, got " & Error'Image);
      Assert (View.Is_Filtered, "filtered");
      Assert (View.Has_Shuffle and then View.Has_Deflate, "both flagged");
   end Test_Filter_Shuffle_Deflate;

   procedure Test_Filter_Bad_Order (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 256);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      --  Deflate then shuffle is not the canonical order: refuse.
      Make_Chunked_Header (Hdr);
      Add_Shuffle_Deflate (Hdr);
      Put_LE16 (Hdr, 113, 1);
      Hdr (121) := Character'Pos ('d');
      Hdr (122) := Character'Pos ('e');
      Hdr (123) := Character'Pos ('f');
      Hdr (124) := Character'Pos ('l');
      Hdr (125) := Character'Pos ('a');
      Hdr (126) := Character'Pos ('t');
      Put_LE32 (Hdr, 129, 6);
      Put_LE16 (Hdr, 137, 2);
      Hdr (145) := Character'Pos ('s');
      Hdr (146) := Character'Pos ('h');
      Hdr (147) := Character'Pos ('u');
      Hdr (148) := Character'Pos ('f');
      Hdr (149) := Character'Pos ('f');
      Hdr (150) := Character'Pos ('l');
      Put_LE32 (Hdr, 153, 4);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = Unsupported, "bad order refused");
   end Test_Filter_Bad_Order;

   procedure Test_Filtered_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr  : Byte_Buffer (1 .. 256);
      Node : Byte_Buffer (1 .. 8_192);
      View : Dataset_View;
      VH   : Hdf5_Spot.V1_Chunk_Tree.Header;
      Raw  : Chunk_Raw;
      O    : Dim_Array;
      Last : Unsigned_64;
      Error : Error_Kind;
   begin
      --  8x8 with 4x4 chunks, deflate: stored sizes 40/42/43/43.
      Make_Chunked_Header (Hdr);
      Put_LE64 (Hdr, 33, 8);
      Put_LE64 (Hdr, 41, 8);
      Put_LE32 (Hdr, 84, 4);
      Put_LE32 (Hdr, 88, 4);
      Add_Deflate (Hdr);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "filtered locate, got " & Error'Image);
      Make_Multi_Node (Node);
      --  Stored (compressed) sizes differ from logical 64.
      Put_LE32 (Node, 25, 40);
      Put_LE32 (Node, 65, 42);
      Put_LE32 (Node, 105, 43);
      Put_LE32 (Node, 145, 43);
      Hdf5_Spot.V1_Chunk_Tree.Parse_Header
        (Node, Node'First, 8, VH, Error);
      Assert (Error = None, "filtered node header");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 0, VH, Raw, O, Last, Error);
      Assert (Raw.Stored_Size = 40, "stored 40");
      Hdf5_Spot.V1_Chunk_Tree.Decode_Entry
        (Node, Node'First, 8, 2, 1, VH, Raw, O, Last, Error);
      Assert (Raw.Stored_Size = 42, "stored 42");
   end Test_Filtered_Node;

   procedure Test_Unshuffle (T : in out Case_T) is
      pragma Unreferenced (T);
      Shuffled : Byte_Buffer (1 .. 16);
      Logical  : Byte_Buffer (1 .. 16);
      Error    : Error_Kind;
   begin
      --  4 x i32 shuffled: byte0s then byte1s then byte2s/byte3s.
      Shuffled :=
        [16#00#, 16#01#, 16#02#, 16#03#,
         16#00#, 16#00#, 16#00#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#];
      Filters.Unshuffle (Shuffled, 16, Logical, 16, 4, Error);
      Assert (Error = None, "unshuffle ok");
      Assert (Logical (1) = 16#00# and then Logical (2) = 16#00#, "elem0");
      Assert (Logical (5) = 16#01# and then Logical (6) = 16#00#, "elem1");
      Assert (Logical (9) = 16#02#, "elem2 b0");
      Assert (Logical (13) = 16#03#, "elem3 b0");
   end Test_Unshuffle;

   Chunk_Layout_Case : aliased Runner.Test_Case;
   Chunk_Node_Case   : aliased Runner.Test_Case;
   Chunk_Multi_Case  : aliased Runner.Test_Case;
   Chunk_MNode_Case  : aliased Runner.Test_Case;
   Chunk_Part_Case   : aliased Runner.Test_Case;
   Chunk_Filt_Case   : aliased Runner.Test_Case;
   Chunk_Defl_Case   : aliased Runner.Test_Case;
   Chunk_ShDe_Case   : aliased Runner.Test_Case;
   Chunk_BadO_Case   : aliased Runner.Test_Case;
   Chunk_FNode_Case  : aliased Runner.Test_Case;
   Chunk_Unsh_Case   : aliased Runner.Test_Case;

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
        Test_Partial_Edge_Accepted'Access);
      Runner.Create (Chunk_Filt_Case, "filtered refused",
        Test_Filtered_Refused'Access);
      Runner.Create (Chunk_Defl_Case, "deflate pipeline",
        Test_Filter_Deflate'Access);
      Runner.Create (Chunk_ShDe_Case, "shuffle+deflate pipeline",
        Test_Filter_Shuffle_Deflate'Access);
      Runner.Create (Chunk_BadO_Case, "bad filter order refused",
        Test_Filter_Bad_Order'Access);
      Runner.Create (Chunk_FNode_Case, "filtered node",
        Test_Filtered_Node'Access);
      Runner.Create (Chunk_Unsh_Case, "unshuffle",
        Test_Unshuffle'Access);
      S.Add_Test (Chunk_Layout_Case'Access);
      S.Add_Test (Chunk_Node_Case'Access);
      S.Add_Test (Chunk_Multi_Case'Access);
      S.Add_Test (Chunk_MNode_Case'Access);
      S.Add_Test (Chunk_Part_Case'Access);
      S.Add_Test (Chunk_Filt_Case'Access);
      S.Add_Test (Chunk_Defl_Case'Access);
      S.Add_Test (Chunk_ShDe_Case'Access);
      S.Add_Test (Chunk_BadO_Case'Access);
      S.Add_Test (Chunk_FNode_Case'Access);
      S.Add_Test (Chunk_Unsh_Case'Access);
      return S;
   end Suite;

end Chunked_Cases;
