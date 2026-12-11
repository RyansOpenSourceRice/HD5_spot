--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.V2_Btree;
with Hdf5_Spot.Fractal_Heap;
with Hdf5_Spot.Links;
with Hdf5_Spot.Attributes;
use type Hdf5_Spot.Fractal_Heap.Id_Kind;
use type Hdf5_Spot.V2_Btree.Header;

package body Dense_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Put_LE16
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_16)
   is
   begin
      Put_U16_LE (Buf, Pos, V);
   end Put_LE16;

   procedure Put_LE32
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_32)
   is
   begin
      Put_U32_LE (Buf, Pos, V);
   end Put_LE32;

   procedure Put_LE64
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_64)
   is
   begin
      Put_U64_LE (Buf, Pos, V);
   end Put_LE64;

   procedure Seal (Buf : in out Byte_Buffer; Last : Positive) is
   begin
      Put_U32_LE
        (Buf, Buffer_Index (Last - 3),
         Jenkins_Lookup3 (Buf (Buf'First .. Buffer_Index (Last - 4))));
   end Seal;

   procedure Put_Bthd
     (Buf : in out Byte_Buffer; Depth : Natural; NRec : Natural)
   is
   begin
      Buf := [others => 0];
      Buf (1 .. 4) := [16#42#, 16#54#, 16#48#, 16#44#]; -- BTHD
      Buf (5) := 0;
      Buf (6) := 5;
      Put_U32_LE (Buf, 7, 512);
      Put_U16_LE (Buf, 11, 11);
      Put_U16_LE (Buf, 13, Unsigned_16 (Depth));
      Buf (15) := 100;
      Buf (16) := 40;
      Put_U64_LE (Buf, 17, 16#1000#);
      Put_U16_LE (Buf, 25, Unsigned_16 (NRec));
      Put_U64_LE (Buf, 27, 5000);
      Seal (Buf, 38);
   end Put_Bthd;

   procedure Put_Frhp
     (Buf : in out Byte_Buffer; Id_Len : Natural)
   is
   begin
      Buf := [others => 0];
      Buf (1 .. 4) := [16#46#, 16#52#, 16#48#, 16#50#]; -- FRHP
      Buf (5) := 0;
      Put_U16_LE (Buf, 6, Unsigned_16 (Id_Len));
      Put_U16_LE (Buf, 8, 0);
      Buf (10) := 2; -- checksummed direct blocks
      Put_U32_LE (Buf, 11, 4096);
      Put_U64_LE (Buf, 23, Unsigned_64'Last);
      Put_U64_LE (Buf, 71, 12);
      Put_U16_LE (Buf, 111, 4);
      Put_U64_LE (Buf, 113, 512);
      Put_U64_LE (Buf, 121, 65536);
      Put_U16_LE (Buf, 129, 32);
      Put_U16_LE (Buf, 131, 1);
      Put_U64_LE (Buf, 133, 16#1000#);
      Buf (141) := 8;
      Buf (142) := 0;
      Seal (Buf, 146);
   end Put_Frhp;

   procedure Test_Btree_Layout (T : in out Case_T) is
      pragma Unreferenced (T);
      B  : Byte_Buffer (1 .. 38);
      H  : Hdf5_Spot.V2_Btree.Header;
      L  : Hdf5_Spot.V2_Btree.Layout;
      E  : Error_Kind;
   begin
      Put_Bthd (B, 2, 1);
      Hdf5_Spot.V2_Btree.Parse_Header (B, 1, 8, 8, H, E);
      Assert (E = None, "BTHD parses");
      Assert (H.Btype = 5 and then H.Node_Size = 512
              and then H.Rec_Size = 11 and then H.Depth = 2,
              "BTHD fields");
      Hdf5_Spot.V2_Btree.Compute_Layout (H, 8, L, E);
      Assert (E = None, "layout computes");
      Assert (L.Caps (0) = 45, "leaf capacity 45");
      Assert (L.Caps (1) = 24, "twig capacity 24");
      Assert (L.Caps (2) = 22, "root capacity 22");
      Assert (L.NRec_W (2) = 1, "child count width 1");
      Assert (L.Total_W (2) = 2, "child total width 2");
   end Test_Btree_Layout;

   procedure Test_Btree_Child_Ptr (T : in out Case_T) is
      pragma Unreferenced (T);
      B  : Byte_Buffer (1 .. 38);
      N  : Byte_Buffer (1 .. 512) := [others => 0];
      H  : Hdf5_Spot.V2_Btree.Header;
      L  : Hdf5_Spot.V2_Btree.Layout;
      E  : Error_Kind;
      A  : File_Offset;
      CN : Natural;
      CT : Unsigned_64;
   begin
      Put_Bthd (B, 1, 1);
      Hdf5_Spot.V2_Btree.Parse_Header (B, 1, 8, 8, H, E);
      Hdf5_Spot.V2_Btree.Compute_Layout (H, 8, L, E);
      N (1 .. 4) := [16#42#, 16#54#, 16#49#, 16#4E#]; -- BTIN
      N (5) := 0;
      N (6) := 5;
      --  One 11-byte record at 7 .. 17.
      N (7 .. 10) := [0, 0, 0, 0];
      --  Two child pairs at 18: address 8 + count 1.
      Put_U64_LE (N, 18, 16#2000#);
      N (26) := 3;
      Put_U64_LE (N, 27, 16#3000#);
      N (35) := 4;
      Seal (N, 39); -- used = 6 + 11 + 2 * 9 = 35 ... checksum at 36
      Hdf5_Spot.V2_Btree.Check_Node (N, 1, H, L, 1, 1, 8, E);
      Assert (E = None, "twig node checksum");
      Hdf5_Spot.V2_Btree.Child_Ptr
        (N, 1, H, L, 1, 1, 0, 8, A, CN, CT, E);
      Assert (E = None and then A = 16#2000# and then CN = 3,
              "child 0 pointer");
      Hdf5_Spot.V2_Btree.Child_Ptr
        (N, 1, H, L, 1, 1, 1, 8, A, CN, CT, E);
      Assert (E = None and then A = 16#3000# and then CN = 4,
              "child 1 pointer");
   end Test_Btree_Child_Ptr;

   procedure Test_Heap_Header (T : in out Case_T) is
      pragma Unreferenced (T);
      B : Byte_Buffer (1 .. 146);
      H : Hdf5_Spot.Fractal_Heap.Header;
      E : Error_Kind;
   begin
      Put_Frhp (B, 7);
      Hdf5_Spot.Fractal_Heap.Parse_Header (B, 1, 8, 8, H, E);
      Assert (E = None, "FRHP parses");
      Assert (H.Id_Len = 7 and then H.Width = 4
              and then H.Start_Size = 512
              and then H.Max_Direct = 65536
              and then H.Max_Bits = 32 and then H.Root_Rows = 8,
              "FRHP fields");
      Assert (Hdf5_Spot.Fractal_Heap.Offset_Width (H) = 4,
              "offset width");
      Assert (Hdf5_Spot.Fractal_Heap.Direct_Header_Bytes (H, 8) = 21,
              "direct header bytes");
      Assert (Hdf5_Spot.Fractal_Heap.Max_Direct_Rows (H) = 9,
              "max direct rows");
   end Test_Heap_Header;

   procedure Test_Heap_Ids (T : in out Case_T) is
      pragma Unreferenced (T);
      HB : Byte_Buffer (1 .. 146);
      H  : Hdf5_Spot.Fractal_Heap.Header;
      H2 : Hdf5_Spot.Fractal_Heap.Header;
      E  : Error_Kind;
      Kind : Hdf5_Spot.Fractal_Heap.Id_Kind;
      Off : Unsigned_64;
      Len : Unsigned_64;
      DA  : Buffer_Index;
      Id7 : Byte_Buffer (1 .. 7) := [others => 0];
      Id17 : Byte_Buffer (1 .. 17) := [others => 0];
   begin
      Put_Frhp (HB, 7);
      Hdf5_Spot.Fractal_Heap.Parse_Header (HB, 1, 8, 8, H, E);

      --  Managed: offset 49, length 14.
      Id7 (1) := 0;
      Id7 (2) := 49;
      Id7 (6) := 14;
      Hdf5_Spot.Fractal_Heap.Decode_Id
        (Id7, H, 8, 8, Kind, Off, Len, DA, E);
      Assert (E = None and then Kind = Hdf5_Spot.Fractal_Heap.Managed
              and then Off = 49 and then Len = 14,
              "managed heap ID");

      --  Tiny: five embedded bytes.
      Id7 := [others => 0];
      Id7 (1) := 16#24#; -- type 2, length 5
      for I in 2 .. 6 loop
         Id7 (I) := Unsigned_8 (I);
      end loop;
      Hdf5_Spot.Fractal_Heap.Decode_Id
        (Id7, H, 8, 8, Kind, Off, Len, DA, E);
      Assert (E = None and then Kind = Hdf5_Spot.Fractal_Heap.Tiny
              and then Len = 5 and then DA = 2,
              "tiny heap ID");

      --  Huge indirect: 6-byte key.
      Id7 := [others => 0];
      Id7 (1) := 16#10#;
      Id7 (2) := 7;
      Hdf5_Spot.Fractal_Heap.Decode_Id
        (Id7, H, 8, 8, Kind, Off, Len, DA, E);
      Assert (E = None
              and then Kind = Hdf5_Spot.Fractal_Heap.Huge_Indirect
              and then Off = 7,
              "huge indirect heap ID");

      --  Huge direct: address + length in a 17-byte ID.
      H2 := H;
      H2.Id_Len := 17;
      Id17 (1) := 16#10#;
      Put_U64_LE (Id17, 2, 16#1000#);
      Put_U64_LE (Id17, 10, 20);
      Hdf5_Spot.Fractal_Heap.Decode_Id
        (Id17, H2, 8, 8, Kind, Off, Len, DA, E);
      Assert (E = None
              and then Kind = Hdf5_Spot.Fractal_Heap.Huge_Direct
              and then Off = 16#1000# and then Len = 20,
              "huge direct heap ID");
   end Test_Heap_Ids;

   procedure Test_Heap_Row_Map (T : in out Case_T) is
      pragma Unreferenced (T);
      B : Byte_Buffer (1 .. 146);
      H : Hdf5_Spot.Fractal_Heap.Header;
      E : Error_Kind;
      Row, Col : Natural;
      Direct : Boolean;
      Base, Size : Unsigned_64;
   begin
      Put_Frhp (B, 7);
      Hdf5_Spot.Fractal_Heap.Parse_Header (B, 1, 8, 8, H, E);
      Hdf5_Spot.Fractal_Heap.Child_For_Offset
        (H, 24618, 0, 8, Row, Col, Direct, Base, Size, E);
      Assert (E = None and then Row = 4 and then Col = 2
              and then Direct and then Base = 24576
              and then Size = 4096,
              "offset 24618 maps to row 4 column 2");
      Assert (Hdf5_Spot.Fractal_Heap.Rows_For_Size (H, 131072) = 7,
              "an indirect block of 131072 bytes has 7 rows");
      Assert (Hdf5_Spot.Fractal_Heap.Row_Base (H, 9) = 524288,
              "row 9 base offset");
   end Test_Heap_Row_Map;

   procedure Test_Direct_Checksum (T : in out Case_T) is
      pragma Unreferenced (T);
      HB : Byte_Buffer (1 .. 146);
      H  : Hdf5_Spot.Fractal_Heap.Header;
      Blk : Byte_Buffer (1 .. 512) := [others => 0];
      E  : Error_Kind;
      DA : Buffer_Index;
   begin
      Put_Frhp (HB, 7);
      Hdf5_Spot.Fractal_Heap.Parse_Header (HB, 1, 8, 8, H, E);
      Blk (1 .. 4) := [16#46#, 16#48#, 16#44#, 16#42#]; -- FHDB
      Blk (5) := 0;
      Put_U64_LE (Blk, 6, 16#1000#);
      Put_U32_LE (Blk, 14, 0);
      --  Checksum over the whole block with the field zeroed.
      Put_U32_LE (Blk, 18, 0);
      Put_U32_LE (Blk, 18, Jenkins_Lookup3 (Blk));
      Hdf5_Spot.Fractal_Heap.Parse_Direct_Block
        (Blk, 1, H, 8, 16#1000#, 0, 512, DA, E);
      Assert (E = None and then DA = 22, "direct block checksum");
      Blk (100) := Blk (100) xor 16#FF#;
      Hdf5_Spot.Fractal_Heap.Parse_Direct_Block
        (Blk, 1, H, 8, 16#1000#, 0, 512, DA, E);
      Assert (E = Bad_Checksum, "corrupt direct block refused");
   end Test_Direct_Checksum;

   procedure Test_Dense_Info (T : in out Case_T) is
      pragma Unreferenced (T);
      B : Byte_Buffer (1 .. 128) := [others => 0];
      Has, Dense : Boolean;
      Heap, Btree : Unsigned_64;
      E : Error_Kind;
   begin
      --  v1-shaped image: one Attribute Info message, flags 3
      --  (creation order tracked and indexed, 2-byte max index).
      B (1) := 1;
      Put_U16_LE (B, 3, 1);
      Put_U32_LE (B, 9, 40);
      Put_U16_LE (B, 17, 16#0015#);
      Put_U16_LE (B, 19, 28);
      B (25) := 0;
      B (26) := 3;
      Put_U16_LE (B, 27, 5);
      Put_U64_LE (B, 29, 16#1000#);
      Put_U64_LE (B, 37, 16#2000#);
      Put_U64_LE (B, 45, 16#3000#);
      Hdf5_Spot.Attributes.Dense_Info
        (B (1 .. 64), 1, 8, 8, Has, Dense, Heap, Btree, E);
      Assert (E = None and then Has and then Dense
              and then Heap = 16#1000# and then Btree = 16#2000#,
              "dense attribute info");

      --  Compact Link Info: both addresses undefined.
      B := [others => 0];
      B (1) := 1;
      Put_U16_LE (B, 3, 1);
      Put_U32_LE (B, 9, 32);
      Put_U16_LE (B, 17, 16#0002#);
      Put_U16_LE (B, 19, 18);
      Put_U64_LE (B, 27, Unsigned_64'Last);
      Put_U64_LE (B, 35, Unsigned_64'Last);
      Hdf5_Spot.Links.Dense_Info
        (B (1 .. 64), 1, 8, 8, Has, Dense, Heap, Btree, E);
      Assert (E = None and then Has and then Dense,
              "compact link info");
   end Test_Dense_Info;

   procedure Test_Link_Body (T : in out Case_T) is
      pragma Unreferenced (T);
      B : Byte_Buffer (1 .. 32) := [others => 0];
      Name : String (1 .. 16);
      Len : Natural;
      Target : File_Offset;
      E : Error_Kind;
   begin
      B (1) := 1; -- version
      B (2) := 0; -- flags, one-byte name length
      B (3) := 3;
      B (4) := Character'Pos ('a');
      B (5) := Character'Pos ('b');
      B (6) := Character'Pos ('c');
      Put_U64_LE (B, 7, 16#2000#);
      Hdf5_Spot.Links.Parse_Link_Body (B, 1, 14, 8, Name, Len, Target, E);
      Assert (E = None and then Len = 3 and then Name (1 .. 3) = "abc"
              and then Target = 16#2000#, "hard link body");

      B (2) := 16#08#; -- link type byte present
      B (3) := 1; -- soft link
      Hdf5_Spot.Links.Parse_Link_Body (B, 1, 15, 8, Name, Len, Target, E);
      Assert (E = Unsupported, "soft link body refused");
   end Test_Link_Body;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      S.Add_Test (Runner.Create
        ("v2 btree header + layout", Test_Btree_Layout'Access));
      S.Add_Test (Runner.Create
        ("v2 btree child pointers", Test_Btree_Child_Ptr'Access));
      S.Add_Test (Runner.Create
        ("fractal heap header", Test_Heap_Header'Access));
      S.Add_Test (Runner.Create
        ("fractal heap IDs", Test_Heap_Ids'Access));
      S.Add_Test (Runner.Create
        ("fractal heap row mapping", Test_Heap_Row_Map'Access));
      S.Add_Test (Runner.Create
        ("direct block checksum", Test_Direct_Checksum'Access));
      S.Add_Test (Runner.Create
        ("dense info messages", Test_Dense_Info'Access));
      S.Add_Test (Runner.Create
        ("link body parse", Test_Link_Body'Access));
      return S;
   end Suite;

end Dense_Cases;
