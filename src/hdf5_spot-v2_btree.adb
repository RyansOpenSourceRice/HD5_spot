--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

with Hdf5_Spot.Object_Header;

package body Hdf5_Spot.V2_Btree is

   Header_Magic : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('B'), Character'Pos ('T'),
      Character'Pos ('H'), Character'Pos ('D')];
   Leaf_Magic : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('B'), Character'Pos ('T'),
      Character'Pos ('L'), Character'Pos ('F')];
   Internal_Magic : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('B'), Character'Pos ('T'),
      Character'Pos ('I'), Character'Pos ('N')];

   --  Bytes needed to encode V (1 .. 8).
   function Bytes_For (V : Unsigned_64) return Natural
   with Post => Bytes_For'Result in 1 .. 8
   is
   begin
      if V <= 16#FF# then
         return 1;
      elsif V <= 16#FFFF# then
         return 2;
      elsif V <= 16#FF_FFFF# then
         return 3;
      elsif V <= 16#FFFF_FFFF# then
         return 4;
      elsif V <= 16#FF_FFFF_FFFF# then
         return 5;
      elsif V <= 16#FFFF_FFFF_FFFF# then
         return 6;
      elsif V <= 16#FF_FFFF_FFFF_FFFF# then
         return 7;
      else
         return 8;
      end if;
   end Bytes_For;

   function Get_Var
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Width : Natural) return Unsigned_64
   is
      R : Unsigned_64 := 0;
      P : Buffer_Index := Pos;
   begin
      for I in 0 .. Width - 1 loop
         pragma Loop_Invariant (P = Pos + Buffer_Index (I + 1) - 1);
         R := R or Shift_Left (Unsigned_64 (Buf (P)), 8 * I);
         exit when I = Width - 1;
         P := P + 1;
      end loop;
      return R;
   end Get_Var;

   procedure Safe_Nat
     (U : Unsigned_64; N : out Natural; OK : out Boolean)
   is
   begin
      N := 0;
      if U > 2_147_483_647 then
         OK := False;
         return;
      end if;
      OK := True;
      N := Natural (U);
   end Safe_Nat;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header;
      Error : out Error_Kind)
   is
      H : Header :=
        (Btype => 0, Node_Size => 12, Rec_Size => 1,
         Depth => 0, Root => 0, Root_NRec => 0, Total => 0);
      Total_Bytes : constant Natural := Header_Bytes (S_Off, S_Len);
      Root_At : constant Buffer_Index := Pos + 16;
      NRec_At : constant Buffer_Index := Pos + 16 + Buffer_Index (S_Off);
      Total_At : constant Buffer_Index := Pos + 18 + Buffer_Index (S_Off);
   begin
      Info := H;
      Error := Bad_Layout;

      if Pos > Buf'Last - 25 then
         Error := Truncated;
         return;
      end if;
      if Buf (Pos .. Pos + 3) /= Header_Magic then
         Error := Bad_Signature;
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      H.Btype := Buf (Pos + 5);
      declare
         NS : constant Unsigned_32 := Get_U32_LE (Buf, Pos + 6);
      begin
         if NS > Unsigned_32 (Max_Node_Bytes) then
            Error := Unsupported;
            return;
         end if;
         H.Node_Size := Natural (NS);
      end;
      H.Rec_Size := Natural (Get_U16_LE (Buf, Pos + 10));
      H.Depth := Natural (Get_U16_LE (Buf, Pos + 12));
      H.Root := Get_Offset_LE (Buf, Root_At, S_Off);
      H.Root_NRec := Natural (Get_U16_LE (Buf, NRec_At));
      H.Total := Get_Offset_LE (Buf, Total_At, S_Len);

      if H.Node_Size < 12 or else H.Node_Size > Max_Node_Bytes then
         Error := Unsupported;
         return;
      end if;
      if H.Rec_Size < 1 or else H.Rec_Size > H.Node_Size then
         return;
      end if;
      if H.Depth > Max_Depth then
         Error := Unsupported;
         return;
      end if;
      if H.Total > 0 and then H.Root_NRec = 0 then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Total_Bytes) then
         Error := Bad_Checksum;
         return;
      end if;
      if not Valid (H) then
         Error := Unsupported;
         return;
      end if;
      Info := H;
      Error := None;
   end Parse_Header;

   procedure Compute_Layout
     (Info  : Header;
      S_Off : Natural;
      L     : out Layout;
      Error : out Error_Kind)
   is
      C  : Capacity_Array (0 .. Max_Depth) := [others => 0];
      TC : Count_Array (0 .. Max_Depth) := [others => 0];
      NW : Width_Array (0 .. Max_Depth) := [others => 0];
      TW : Width_Array (0 .. Max_Depth) := [others => 0];
      W1 : Natural;
      W2 : Natural;
      Base : Unsigned_64;
      Avail : Unsigned_64;
      Den : Unsigned_64;
      C64 : Unsigned_64;
      Tmp : Unsigned_64;
   begin
      L := (Caps => C, Total_Caps => TC, NRec_W => NW, Total_W => TW);
      Error := Bad_Layout;

      C (0) := (Info.Node_Size - 10) / Info.Rec_Size;
      if C (0) < 1 then
         Error := Unsupported;
         return;
      end if;
      TC (0) := Unsigned_64 (C (0));

      for Level in 1 .. Info.Depth loop
         pragma Loop_Invariant (Level <= Info.Depth);
         if C (Level - 1) < 1 then
            Error := Unsupported;
            return;
         end if;
         NW (Level) := Bytes_For (Unsigned_64 (C (Level - 1)));
         if Level = 1 then
            TW (Level) := 0;
         else
            TW (Level) := Bytes_For (TC (Level - 1));
         end if;
         W1 := NW (Level);
         W2 := TW (Level);
         Base := 10 + Unsigned_64 (S_Off) + Unsigned_64 (W1)
           + Unsigned_64 (W2);
         if Base > Unsigned_64 (Info.Node_Size - 4) then
            Error := Unsupported;
            return;
         end if;
         Avail := Unsigned_64 (Info.Node_Size) - Base;
         Den := Unsigned_64 (Info.Rec_Size) + Unsigned_64 (S_Off)
           + Unsigned_64 (W1) + Unsigned_64 (W2);
         if Den = 0 then
            Error := Unsupported;
            return;
         end if;
         C64 := Avail / Den;
         if C64 < 1 or else C64 > Unsigned_64 (Natural'Last) then
            Error := Unsupported;
            return;
         end if;
         C (Level) := Natural (C64);
         Tmp := (C64 + 1) * TC (Level - 1);
         if (C64 + 1) /= 0
           and then Tmp / (C64 + 1) /= TC (Level - 1)
         then
            TC (Level) := Unsigned_64'Last;
         else
            TC (Level) := Tmp;
         end if;
      end loop;

      L := (Caps => C, Total_Caps => TC, NRec_W => NW, Total_W => TW);
      Error := None;
   end Compute_Layout;

   procedure Check_Node
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Info  : Header;
      L     : Layout;
      Level : Natural;
      NRec  : Natural;
      S_Off : Natural;
      Error : out Error_Kind)
   is
      Used : Natural;
      U    : Unsigned_64;
      Step : Unsigned_64;
      OK   : Boolean;
   begin
      Error := Bad_Layout;
      if Pos > Buf'Last - 4 then
         Error := Truncated;
         return;
      end if;
      if Level = 0 then
         if Buf (Pos .. Pos + 3) /= Leaf_Magic then
            Error := Bad_Signature;
            return;
         end if;
      else
         if Buf (Pos .. Pos + 3) /= Internal_Magic then
            Error := Bad_Signature;
            return;
         end if;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      if Buf (Pos + 5) /= Info.Btype then
         Error := Bad_Layout;
         return;
      end if;
      if NRec > L.Caps (Level) then
         Error := Bad_Layout;
         return;
      end if;

      U := 6 + Unsigned_64 (NRec) * Unsigned_64 (Info.Rec_Size);
      if Level > 0 then
         Step := Unsigned_64 (S_Off)
           + Unsigned_64 (L.NRec_W (Level))
           + Unsigned_64 (L.Total_W (Level));
         U := U + Unsigned_64 (NRec + 1) * Step;
      end if;
      if U > Unsigned_64 (Info.Node_Size) - 4 then
         Error := Bad_Layout;
         return;
      end if;
      Safe_Nat (U, Used, OK);
      if not OK then
         Error := Unsupported;
         return;
      end if;
      if Used > Info.Node_Size - 4 or else Used > 65_532 then
         Error := Bad_Layout;
         return;
      end if;
      if Used < 1 then
         Error := Bad_Layout;
         return;
      end if;

      --  The checksum follows the used records/pointers, not the
      --  allocated node size; the rest of the node is unused padding.
      if not Object_Header.Checksum_OK (Buf, Pos, Used + 4) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Check_Node;

   procedure Record_Pos
     (Pos    : Buffer_Index;
      Info   : Header;
      Index  : Natural;
      Rec_At : out Buffer_Index;
      Error  : out Error_Kind)
   is
      U   : Unsigned_64;
      UAt : Natural;
      OK  : Boolean;
   begin
      Rec_At := Pos;
      Error := Bad_Layout;
      U := 6 + Unsigned_64 (Index) * Unsigned_64 (Info.Rec_Size);
      if U > Unsigned_64 (Info.Node_Size) - 4 then
         return;
      end if;
      Safe_Nat (U, UAt, OK);
      if not OK or else UAt > Buffer_Index'Last - Pos then
         return;
      end if;
      Rec_At := Pos + Buffer_Index (UAt);
      Error := None;
   end Record_Pos;

   procedure Child_Ptr
     (Buf       : Byte_Buffer;
      Pos       : Buffer_Index;
      Info      : Header;
      L         : Layout;
      Level     : Natural;
      NRec      : Natural;
      Index     : Natural;
      S_Off     : Natural;
      Addr      : out File_Offset;
      Child_N   : out Natural;
      Total_N   : out Unsigned_64;
      Error     : out Error_Kind)
   is
      Step : Unsigned_64;
      Base : Unsigned_64;
      Off  : Unsigned_64;
      Limit : Unsigned_64;
      P    : Buffer_Index;
      V    : Unsigned_64;
      CN   : Natural;
      OK   : Boolean;
   begin
      Addr := 0;
      Child_N := 0;
      Total_N := 0;
      Error := Bad_Layout;
      Step := Unsigned_64 (S_Off)
        + Unsigned_64 (L.NRec_W (Level))
        + Unsigned_64 (L.Total_W (Level));
      Base := 6 + Unsigned_64 (NRec) * Unsigned_64 (Info.Rec_Size);
      Off := Base + Unsigned_64 (Index) * Step;
      Limit := Unsigned_64 (Info.Node_Size) - 4;
      if Step < 1 then
         return;
      end if;
      if Base + (Unsigned_64 (NRec) + 1) * Step > Limit then
         return;
      end if;
      if Off + Step > Limit then
         return;
      end if;
      if Off > 2_147_483_647 then
         return;
      end if;
      if Off > Unsigned_64 (Buffer_Index'Last - Pos) then
         return;
      end if;
      if Natural (Off) > Buffer_Index'Last - Pos then
         return;
      end if;
      P := Pos + Buffer_Index (Natural (Off));
      if P > Buf'Last - 24 then
         return;
      end if;
      Addr := Get_Offset_LE (Buf, P, S_Off);
      V := Get_Var (Buf, P + Buffer_Index (S_Off), L.NRec_W (Level));
      Safe_Nat (V, CN, OK);
      if not OK then
         return;
      end if;
      Child_N := CN;
      if L.Total_W (Level) > 0 then
         Total_N := Get_Var
           (Buf, P + Buffer_Index (S_Off + L.NRec_W (Level)),
            L.Total_W (Level));
      else
         Total_N := Unsigned_64 (Child_N);
      end if;
      Error := None;
   end Child_Ptr;

   procedure Link_Name_Record
     (Buf    : Byte_Buffer;
      Pos    : Buffer_Index;
      Info   : Header;
      Id_Len : Natural;
      Hash   : out Unsigned_32;
      Id_Pos : out Buffer_Index;
      Error  : out Error_Kind)
   is
   begin
      Hash := 0;
      Id_Pos := Pos;
      Error := Bad_Layout;
      if Info.Rec_Size < 4 + Id_Len then
         return;
      end if;
      Hash := Get_U32_LE (Buf, Pos);
      Id_Pos := Pos + 4;
      Error := None;
   end Link_Name_Record;

   procedure Attr_Name_Record
     (Buf    : Byte_Buffer;
      Pos    : Buffer_Index;
      Info   : Header;
      Hash   : out Unsigned_32;
      Id_Pos : out Buffer_Index;
      Error  : out Error_Kind)
   is
   begin
      Hash := 0;
      Id_Pos := Pos;
      Error := Bad_Layout;
      --  8-byte heap ID, 1-byte message flags, 4-byte creation
      --  order, 4-byte name hash.
      if Info.Rec_Size < 17 then
         return;
      end if;
      Id_Pos := Pos;
      Hash := Get_U32_LE (Buf, Pos + 13);
      Error := None;
   end Attr_Name_Record;

   procedure Huge_Record
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Info  : Header;
      S_Off : Natural;
      S_Len : Natural;
      Addr  : out File_Offset;
      Len   : out Unsigned_64;
      Id    : out Unsigned_64;
      Error : out Error_Kind)
   is
   begin
      Addr := 0;
      Len := 0;
      Id := 0;
      Error := Bad_Layout;
      if Info.Rec_Size < S_Off + 2 * S_Len then
         return;
      end if;
      Addr := Get_Offset_LE (Buf, Pos, S_Off);
      Len := Get_Offset_LE (Buf, Pos + Buffer_Index (S_Off), S_Len);
      Id := Get_Offset_LE
        (Buf, Pos + Buffer_Index (S_Off + S_Len), S_Len);
      Error := None;
   end Huge_Record;


   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
        when 2 => 16#FFFF#,
        when 4 => 16#FFFF_FFFF#,
        when others => Unsigned_64'Last)
   with Inline;

   procedure Chunk_Record
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      Info     : Header;
      Rank     : Natural;
      S_Off    : Natural;
      Filtered : Boolean;
      Origin   : out Dataset.Dim_Array;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   is
      SW : Natural := 0;
      SO : Natural;
      A  : Unsigned_64;
   begin
      Origin := [others => 0];
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if Rank not in 1 .. Dataset.Max_Dims then
         return;
      end if;
      if Info.Rec_Size < S_Off + Rank * 8 then
         return;
      end if;
      --  On-disk record: address, then (filtered only) stored size and
      --  filter mask, then Rank 8-byte scaled offsets.
      A := Get_Offset_LE (Buf, Pos, S_Off);
      if Filtered then
         SW := Info.Rec_Size - S_Off - 4 - Rank * 8;
         if SW not in 1 .. 8 then
            return;
         end if;
         Raw.Stored_Size :=
           Get_Var (Buf, Pos + Buffer_Index (S_Off), SW);
         Raw.Filter_Mask :=
           Get_U32_LE (Buf, Pos + Buffer_Index (S_Off + SW));
         SO := S_Off + SW + 4;
      else
         if Info.Rec_Size /= S_Off + Rank * 8 then
            return;
         end if;
         SO := S_Off;
      end if;
      for D in 1 .. Rank loop
         Origin (D) := Get_U64_LE
           (Buf, Buffer_Index (Pos + SO + (D - 1) * 8));
      end loop;
      if A = Undefined_Offset (S_Off) then
         Error := None;
         return;
      end if;
      Raw.Addr := A;
      Raw.Defined := True;
      Error := None;
   end Chunk_Record;

end Hdf5_Spot.V2_Btree;
