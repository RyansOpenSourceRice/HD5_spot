--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Symbol; use Hdf5_Spot.Symbol;

package body Symbol_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Put_LE16 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_16)
   is
   begin
      Buf (Pos) := Unsigned_8 (V and 16#FF#);
      Buf (Pos + 1) := Unsigned_8 (Shift_Right (V, 8) and 16#FF#);
   end Put_LE16;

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

   procedure Test_Symbol_Message (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 4096) := [others => 0];
      Table : Symbol_Table;
      Error : Error_Kind;
   begin
      Hdr (1) := 1;
      Put_LE16 (Hdr, 3, 1);
      Put_LE16 (Hdr, 17, Msg_Symbol_Table);
      Put_LE16 (Hdr, 19, 16);
      Put_LE64 (Hdr, 25, 800);
      Put_LE64 (Hdr, 33, 900);
      Parse_Header (Hdr, Hdr'First, 8, Table, Error);
      Assert (Error = None, "symbol message found, got " & Error'Image);
      Assert (Table.Btree_Addr = 800, "btree address");
      Assert (Table.Heap_Addr = 900, "heap address");
   end Test_Symbol_Message;

   procedure Test_Btree_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 48);
      Head : Btree_Head;
      Error : Error_Kind;
      Key_Off : Unsigned_64;
      Child : File_Offset;
   begin
      Node := [others => 0];
      Node (1 .. 4) := Btree_Signature;
      Node (5) := 0;
      Node (6) := 0;
      Put_LE16 (Node, 7, 1);
      Put_LE64 (Node, 9, Unsigned_64'Last);
      Put_LE64 (Node, 17, Unsigned_64'Last);
      Put_LE64 (Node, 25, 0);
      Put_LE64 (Node, 33, 1234);
      Put_LE64 (Node, 41, 0);
      Parse_Btree_Head (Node, Node'First, 8, 8, Head, Error);
      Assert (Error = None, "btree head ok, got " & Error'Image);
      Assert (Head.Level = 0 and then Head.Entries_Used = 1, "leaf, 1 used");
      Assert (Btree_Node_Bytes (1, 8, 8) = 48, "node size 48");
      Btree_Entry
        (Node, Node'First, 0, 1, 8, 8, Key_Off, Child, Error);
      Assert (Error = None, "entry ok");
      Assert (Key_Off = 0 and then Child = 1234, "key 0, child 1234");
   end Test_Btree_Node;

   procedure Test_Btree_Rejects (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 48) := [others => 0];
      Head : Btree_Head;
      Error : Error_Kind;
   begin
      Parse_Btree_Head (Node, Node'First, 8, 8, Head, Error);
      Assert (Error = Bad_Signature, "zeroed node is Bad_Signature");
      Node (1 .. 4) := Btree_Signature;
      Node (5) := 1;
      Parse_Btree_Head (Node, Node'First, 8, 8, Head, Error);
      Assert (Error = Unsupported, "chunk btree is Unsupported");
   end Test_Btree_Rejects;

   procedure Test_Snod_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 48);
      Count : Natural;
      Error : Error_Kind;
      Name_Off : Unsigned_64;
      Hdr_Addr : File_Offset;
      Cache : Unsigned_8;
   begin
      Node := [others => 0];
      Node (1 .. 4) := Snod_Signature;
      Node (5) := 1;
      Put_LE16 (Node, 7, 1);
      Put_LE64 (Node, 9, 16);
      Put_LE64 (Node, 17, 5678);
      Node (25) := 0;
      Node (26) := 0;
      Node (27) := 0;
      Node (28) := 0;
      Parse_Snod_Head (Node, Node'First, 8, Count, Error);
      Assert (Error = None, "snod head ok, got " & Error'Image);
      Assert (Count = 1, "one symbol");
      Assert (Snod_Node_Bytes (1, 8) = 48, "snod size 48");
      Snod_Entry
        (Node, Node'First, 0, 1, 8, Name_Off, Hdr_Addr, Cache, Error);
      Assert (Error = None, "snod entry ok");
      Assert (Name_Off = 16 and then Hdr_Addr = 5678 and then Cache = 0,
        "entry fields");
   end Test_Snod_Node;

   procedure Test_Heap_Head (T : in out Case_T) is
      pragma Unreferenced (T);
      Heap : Byte_Buffer (1 .. 32);
      Head : Heap_Head;
      Error : Error_Kind;
   begin
      Heap := [others => 0];
      Heap (1 .. 4) := Heap_Signature;
      Heap (5) := 0;
      Put_LE64 (Heap, 9, 512);
      Put_LE64 (Heap, 17, Unsigned_64'Last);
      Put_LE64 (Heap, 25, 2048);
      Parse_Heap_Head (Heap, Heap'First, 8, 8, Head, Error);
      Assert (Error = None, "heap head ok, got " & Error'Image);
      Assert (Head.Data_Size = 512, "data size");
      Assert (Head.Data_Addr = 2048, "data address");
   end Test_Heap_Head;

   procedure Test_Heap_Name (T : in out Case_T) is
      pragma Unreferenced (T);
      Seg : Byte_Buffer (1 .. 300) := [others => 65];
      Name : Byte_Buffer (1 .. Buffer_Index (Max_Name_Len));
      Len : Natural;
      Error : Error_Kind;
   begin
      Seg (1 .. 5) := [72, 69, 76, 76, 79];
      Seg (6) := 0;
      Heap_Name (Seg (1 .. 100), Name, Len, Error);
      Assert (Error = None, "name found, got " & Error'Image);
      Assert (Len = 5, "length 5");
      Assert (Name (1 .. 5) = [72, 69, 76, 76, 79], "HELLO");
      Seg (1) := 0;
      Heap_Name (Seg (1 .. 100), Name, Len, Error);
      Assert (Error = None and then Len = 0, "empty name at offset 0");
      declare
         Long : Byte_Buffer (1 .. 300) := [others => 65];
      begin
         Heap_Name (Long, Name, Len, Error);
         Assert (Error = Truncated, "300 bytes without NUL is Truncated");
      end;
   end Test_Heap_Name;

   procedure Test_Node_Caps (T : in out Case_T) is
      pragma Unreferenced (T);
   begin
      Assert (Max_Btree_Entries (8, 8) = 4_094, "8/8 btree cap");
      Assert (Max_Btree_Entries (2, 2) = 16_380, "2/2 btree cap");
      Assert (Max_Snod_Entries (8) = 1_638, "8/8 snod cap");
      Assert (Max_Snod_Entries (2) = 2_340, "2/2 snod cap");
      Assert (Max_Tree_Depth = 64, "depth cap 64");
   end Test_Node_Caps;

   procedure Test_Btree_Large_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 5_000) := [others => 0];
      Head : Btree_Head;
      Error : Error_Kind;
      Small : Byte_Buffer (1 .. 16) := [others => 0];
   begin
      Node (1 .. 4) := Btree_Signature;
      Node (5) := 0;
      Node (6) := 0;
      Put_LE16 (Node, 7, 300);
      Parse_Btree_Head (Node, Node'First, 8, 8, Head, Error);
      Assert (Error = None, "300 entries fit, got " & Error'Image);
      Assert (Head.Entries_Used = 300, "300 used");
      Assert (Btree_Node_Bytes (300, 8, 8) = 4_832, "300-entry bytes");

      Small (1 .. 4) := Btree_Signature;
      Small (5) := 0;
      Small (6) := 0;
      Put_LE16 (Small, 7, 4_095);
      Parse_Btree_Head (Small, Small'First, 8, 8, Head, Error);
      Assert (Error = Unsupported, "over-64KiB node rejected");
   end Test_Btree_Large_Node;

   procedure Test_Snod_Large_Node (T : in out Case_T) is
      pragma Unreferenced (T);
      Node : Byte_Buffer (1 .. 5_000) := [others => 0];
      Count : Natural;
      Error : Error_Kind;
      Small : Byte_Buffer (1 .. 16) := [others => 0];
   begin
      Node (1 .. 4) := Snod_Signature;
      Node (5) := 1;
      Put_LE16 (Node, 7, 300);
      Parse_Snod_Head (Node, Node'First, 8, Count, Error);
      Assert (Error = None, "300 symbols fit, got " & Error'Image);
      Assert (Count = 300, "300 symbols");

      Small (1 .. 4) := Snod_Signature;
      Small (5) := 1;
      Put_LE16 (Small, 7, 1_639);
      Parse_Snod_Head (Small, Small'First, 8, Count, Error);
      Assert (Error = Unsupported, "over-64KiB SNOD rejected");
   end Test_Snod_Large_Node;

   Leaf_Case   : aliased Runner.Test_Case;
   Msg_Case    : aliased Runner.Test_Case;
   Rej_Case    : aliased Runner.Test_Case;
   Snod_Case   : aliased Runner.Test_Case;
   Heap_Case   : aliased Runner.Test_Case;
   Name_Case   : aliased Runner.Test_Case;
   Caps_Case   : aliased Runner.Test_Case;
   Big_B_Case  : aliased Runner.Test_Case;
   Big_S_Case  : aliased Runner.Test_Case;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      Runner.Create (Msg_Case, "symbol message",
        Test_Symbol_Message'Access);
      Runner.Create (Leaf_Case, "btree node", Test_Btree_Node'Access);
      Runner.Create (Rej_Case, "btree rejects", Test_Btree_Rejects'Access);
      Runner.Create (Snod_Case, "snod node", Test_Snod_Node'Access);
      Runner.Create (Heap_Case, "heap head", Test_Heap_Head'Access);
      Runner.Create (Name_Case, "heap name", Test_Heap_Name'Access);
      Runner.Create (Caps_Case, "node caps", Test_Node_Caps'Access);
      Runner.Create (Big_B_Case, "large btree node",
        Test_Btree_Large_Node'Access);
      Runner.Create (Big_S_Case, "large snod node",
        Test_Snod_Large_Node'Access);
      S.Add_Test (Msg_Case'Access);
      S.Add_Test (Leaf_Case'Access);
      S.Add_Test (Rej_Case'Access);
      S.Add_Test (Snod_Case'Access);
      S.Add_Test (Heap_Case'Access);
      S.Add_Test (Name_Case'Access);
      S.Add_Test (Caps_Case'Access);
      S.Add_Test (Big_B_Case'Access);
      S.Add_Test (Big_S_Case'Access);
      return S;
   end Suite;

end Symbol_Cases;
