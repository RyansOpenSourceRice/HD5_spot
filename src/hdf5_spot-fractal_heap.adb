--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

with Hdf5_Spot.Object_Header;

with Hdf5_Spot.V2_Btree;

package body Hdf5_Spot.Fractal_Heap is

   Header_Magic  : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('F'), Character'Pos ('R'),
      Character'Pos ('H'), Character'Pos ('P')];
   Direct_Magic  : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('F'), Character'Pos ('H'),
      Character'Pos ('D'), Character'Pos ('B')];
   Indirect_Magic : constant Byte_Buffer (1 .. 4) :=
     [Character'Pos ('F'), Character'Pos ('H'),
      Character'Pos ('I'), Character'Pos ('B')];



   function Pow2 (N : Natural) return Unsigned_64
   with Post => Pow2'Result >= 1
   is
      R : Unsigned_64 := 1;
   begin
      for I in 1 .. N loop
         pragma Loop_Invariant (I <= N);
         pragma Loop_Invariant (R >= 1);
         if R > Unsigned_64'Last / 2 then
            return Unsigned_64'Last;
         end if;
         R := R * 2;
      end loop;
      return R;
   end Pow2;

   function Mul_Sat (A, B : Unsigned_64) return Unsigned_64 is
   begin
      if A = 0 or else B = 0 then
         return 0;
      end if;
      if A > Unsigned_64'Last / B then
         return Unsigned_64'Last;
      end if;
      return A * B;
   end Mul_Sat;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header;
      Error : out Error_Kind)
   is
      H : Header :=
        (Id_Len => 1, Filter_Len => 0, Flags => 0,
         Max_Managed => 1, Huge_Btree => 0, Num_Managed => 0,
         Num_Huge => 0, Num_Tiny => 0, Width => 1, Start_Size => 1,
         Max_Direct => 1, Max_Bits => 1, Root_Addr => 0, Root_Rows => 0);
      Base : constant Natural := 146;
   begin
      Info := H;
      Error := Bad_Layout;

      if Buf (Pos .. Pos + 3) /= Header_Magic then
         Error := Bad_Signature;
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;

      H.Id_Len := Natural (Get_U16_LE (Buf, Pos + 5));
      H.Filter_Len := Natural (Get_U16_LE (Buf, Pos + 7));
      H.Flags := Buf (Pos + 9);

      if H.Filter_Len /= 0 then
         --  Filtered fractal heaps (objects compressed by the heap's
         --  own pipeline) are not produced by the public HDF5 API and
         --  are refused rather than misread.
         Error := Unsupported;
         return;
      end if;
      if H.Id_Len < 1 or else H.Id_Len > Max_Id_Len then
         Error := Unsupported;
         return;
      end if;

      H.Max_Managed := Unsigned_64 (Get_U32_LE (Buf, Pos + 10));
      H.Huge_Btree := Get_Offset_LE (Buf, Pos + 22, S_Off);
      H.Num_Managed := Get_Offset_LE (Buf, Pos + 70, S_Len);
      H.Num_Huge := Get_Offset_LE (Buf, Pos + 86, S_Len);
      H.Num_Tiny := Get_Offset_LE (Buf, Pos + 102, S_Len);
      H.Width := Natural (Get_U16_LE (Buf, Pos + 110));
      H.Start_Size := Get_Offset_LE (Buf, Pos + 112, S_Len);
      H.Max_Direct := Get_Offset_LE (Buf, Pos + 120, S_Len);
      H.Max_Bits := Natural (Get_U16_LE (Buf, Pos + 128));
      H.Root_Addr := Get_Offset_LE (Buf, Pos + 132, S_Off);
      H.Root_Rows := Natural (Get_U16_LE (Buf, Pos + 140));

      if H.Max_Managed < 1 then
         Error := Unsupported;
         return;
      end if;
      if H.Width < 1 or else H.Width > 1024 then
         Error := Unsupported;
         return;
      end if;
      --  Width and block sizes must be powers of two.
      if (Unsigned_64 (H.Width) and Unsigned_64 (H.Width - 1)) /= 0 then
         Error := Unsupported;
         return;
      end if;
      if H.Start_Size < 2
        or else (H.Start_Size and (H.Start_Size - 1)) /= 0
      then
         Error := Unsupported;
         return;
      end if;
      if H.Max_Direct < H.Start_Size
        or else (H.Max_Direct and (H.Max_Direct - 1)) /= 0
      then
         Error := Unsupported;
         return;
      end if;
      if H.Max_Bits < 1 or else H.Max_Bits > 64 then
         Error := Unsupported;
         return;
      end if;
      if H.Root_Rows > Max_Rows then
         Error := Unsupported;
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Base) then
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

   function Max_Direct_Rows (Info : Header) return Natural is
      R : Natural := 0;
   begin
      while R < Max_Rows and then Row_Size (Info, R) <= Info.Max_Direct loop
         pragma Loop_Variant (Decreases => Max_Rows - R);
         R := R + 1;
      end loop;
      return R;
   end Max_Direct_Rows;

   function Row_Size (Info : Header; Row : Natural) return Unsigned_64 is
   begin
      if Row <= 1 then
         return Info.Start_Size;
      else
         return Mul_Sat (Info.Start_Size, Pow2 (Row - 1));
      end if;
   end Row_Size;

   function Row_Base (Info : Header; Row : Natural) return Unsigned_64 is
   begin
      if Row = 0 then
         return 0;
      else
         return Mul_Sat
           (Mul_Sat (Unsigned_64 (Info.Width), Info.Start_Size),
            Pow2 (Row - 1));
      end if;
   end Row_Base;

   function Rows_For_Size
     (Info : Header; Size : Unsigned_64) return Natural
   is
      Unit : constant Unsigned_64 :=
        Unsigned_64 (Info.Width) * Info.Start_Size;
      R    : Natural := 1;
      Have : Unsigned_64 := Unit;
   begin
      if Unit = 0 then
         return 1;
      end if;
      while Have < Size and then R < Max_Rows loop
         pragma Loop_Variant (Decreases => Max_Rows - R);
         if Have > Unsigned_64'Last / 2 then
            return Max_Rows;
         end if;
         Have := Have * 2;
         R := R + 1;
      end loop;
      return R;
   end Rows_For_Size;

   procedure Child_Counts
     (Info     : Header;
      Rows     : Natural;
      Direct_N : out Natural;
      Indir_N  : out Natural;
      Error    : out Error_Kind)
   is
      M : constant Natural := Max_Direct_Rows (Info);
   begin
      Direct_N := 0;
      Indir_N := 0;
      Error := Bad_Layout;
      if Rows > Max_Rows or else Info.Width < 1 then
         return;
      end if;
      declare
         D64 : Unsigned_64;
         I64 : Unsigned_64;
      begin
         if Rows <= M then
            D64 := Unsigned_64 (Rows) * Unsigned_64 (Info.Width);
            I64 := 0;
         else
            D64 := Unsigned_64 (M) * Unsigned_64 (Info.Width);
            I64 := Unsigned_64 (Rows - M) * Unsigned_64 (Info.Width);
         end if;
         if D64 + I64 > Unsigned_64 (Indirect_Count_Max) then
            Error := Unsupported;
            return;
         end if;
         Direct_N := Natural (D64);
         Indir_N := Natural (I64);
      end;
      Error := None;
   end Child_Counts;

   procedure Child_For_Offset
     (Info        : Header;
      Off         : Unsigned_64;
      Block_Base  : Unsigned_64;
      Rows        : Natural;
      Row         : out Natural;
      Col         : out Natural;
      Is_Direct   : out Boolean;
      Child_Base  : out Unsigned_64;
      Child_Size  : out Unsigned_64;
      Error       : out Error_Kind)
   is
      Local : Unsigned_64;
      M     : constant Natural := Max_Direct_Rows (Info);
      Found : Boolean := False;
      R     : Natural := 0;
      RS    : Unsigned_64;
      RB    : Unsigned_64;
      Cov   : Unsigned_64;
   begin
      Row := 0;
      Col := 0;
      Is_Direct := False;
      Child_Base := 0;
      Child_Size := 0;
      Error := Bad_Offset;
      if Rows = 0 or else Rows > Max_Rows then
         return;
      end if;
      if Off < Block_Base then
         return;
      end if;
      Local := Off - Block_Base;

      while R < Rows and then not Found loop
         pragma Loop_Variant (Decreases => Rows - R);
         RS := Row_Size (Info, R);
         if RS = 0 then
            Error := Bad_Layout;
            return;
         end if;
         RB := Row_Base (Info, R);
         Cov := Mul_Sat (Unsigned_64 (Info.Width), RS);
         if Local < RB then
            Error := Bad_Layout;
            return;
         elsif Local - RB < Cov then
            Found := True;
            Row := R;
         else
            R := R + 1;
         end if;
      end loop;

      if not Found then
         Error := Bad_Offset;
         return;
      end if;
      declare
         C64 : constant Unsigned_64 :=
           (Local - Row_Base (Info, Row)) / Row_Size (Info, Row);
      begin
         if C64 >= Unsigned_64 (Info.Width) then
            Error := Bad_Offset;
            return;
         end if;
         Col := Natural (C64);
      end;
      Child_Base := Block_Base + Row_Base (Info, Row)
        + Unsigned_64 (Col) * Row_Size (Info, Row);
      Child_Size := Row_Size (Info, Row);
      Is_Direct := Row < M;
      Error := None;
   end Child_For_Offset;

   function Indirect_Header_Bytes
     (Info : Header; Rows : Natural; S_Off : Natural) return Natural
   is
      M : constant Natural := Max_Direct_Rows (Info);
   begin
      declare
         D : constant Unsigned_64 :=
           (if Rows <= M then Unsigned_64 (Rows)
            else Unsigned_64 (M)) * Unsigned_64 (Info.Width);
         I : constant Unsigned_64 :=
           (if Rows <= M then 0
            else Unsigned_64 (Rows - M) * Unsigned_64 (Info.Width));
         Total : constant Unsigned_64 :=
           9 + Unsigned_64 (S_Off) + Unsigned_64 (Offset_Width (Info))
           + (D + I) * Unsigned_64 (S_Off);
      begin
         if Total > Unsigned_64 (Max_Block_Bytes) then
            return Max_Block_Bytes + 1;
         end if;
         if Total < 13 then
            return 13;
         end if;
         return Natural (Total);
      end;
   end Indirect_Header_Bytes;

   procedure Parse_Direct_Block
     (Buf        : in out Byte_Buffer;
      Pos        : Buffer_Index;
      Info       : Header;
      S_Off      : Natural;
      Heap_Addr  : File_Offset;
      Block_Off  : Unsigned_64;
      Block_Size : Natural;
      Data_At    : out Buffer_Index;
      Error      : out Error_Kind)
   is
      HB      : constant Natural := Direct_Header_Bytes (Info, S_Off);
      BOff_At : constant Buffer_Index := Pos + 5 + Buffer_Index (S_Off);
      Chk_At  : constant Buffer_Index :=
        Pos + 5 + Buffer_Index (S_Off) + Buffer_Index (Offset_Width (Info));
      Stored  : Unsigned_32;
      OK      : Boolean;
   begin
      Data_At := Pos;
      Error := Bad_Layout;
      if Buf (Pos .. Pos + 3) /= Direct_Magic then
         Error := Bad_Signature;
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      if Get_Offset_LE (Buf, Pos + 5, S_Off) /= Heap_Addr then
         Error := Bad_Layout;
         return;
      end if;
      if BOff_At > Buf'Last - 8 then
         Error := Truncated;
         return;
      end if;
      if V2_Btree.Get_Var (Buf, BOff_At, Offset_Width (Info)) /= Block_Off then
         Error := Bad_Layout;
         return;
      end if;
      if (Info.Flags and 16#02#) /= 0 then
         if Natural (Chk_At) + 3 > Natural (Pos) + Block_Size - 1 then
            Error := Bad_Layout;
            return;
         end if;
         Stored := Get_U32_LE (Buf, Chk_At);
         Put_U32_LE (Buf, Chk_At, 0);
         OK := Jenkins_Lookup3
           (Buf (Pos .. Pos + Buffer_Index (Block_Size) - 1)) = Stored;
         Put_U32_LE (Buf, Chk_At, Stored);
         if not OK then
            Error := Bad_Checksum;
            return;
         end if;
      end if;
      Data_At := Pos + Buffer_Index (HB);
      Error := None;
   end Parse_Direct_Block;

   procedure Parse_Indirect_Block
     (Buf       : Byte_Buffer;
      Pos       : Buffer_Index;
      Info      : Header;
      S_Off     : Natural;
      Heap_Addr : File_Offset;
      Block_Off : Unsigned_64;
      Rows      : Natural;
      Direct_N  : out Natural;
      Indir_N   : out Natural;
      Children_At : out Buffer_Index;
      Error     : out Error_Kind)
   is
      D : Natural;
      I : Natural;
      CE : Error_Kind;
      HB : constant Natural := Indirect_Header_Bytes (Info, Rows, S_Off);
      BOff_At : constant Buffer_Index := Pos + 5 + Buffer_Index (S_Off);
   begin
      Direct_N := 0;
      Indir_N := 0;
      Children_At := Pos;
      Error := Bad_Layout;
      Child_Counts (Info, Rows, D, I, CE);
      if CE /= None then
         Error := CE;
         return;
      end if;
      if HB > Max_Block_Bytes then
         Error := Unsupported;
         return;
      end if;
      if Buf (Pos .. Pos + 3) /= Indirect_Magic then
         Error := Bad_Signature;
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      if Get_Offset_LE (Buf, Pos + 5, S_Off) /= Heap_Addr then
         Error := Bad_Layout;
         return;
      end if;
      if BOff_At > Buf'Last - 8 then
         Error := Truncated;
         return;
      end if;
      if V2_Btree.Get_Var (Buf, BOff_At, Offset_Width (Info)) /= Block_Off then
         Error := Bad_Layout;
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, HB) then
         Error := Bad_Checksum;
         return;
      end if;
      Direct_N := D;
      Indir_N := I;
      Children_At := Pos + Buffer_Index (5 + S_Off + Offset_Width (Info));
      Error := None;
   end Parse_Indirect_Block;

   function Indirect_Child
     (Buf         : Byte_Buffer;
      Children_At : Buffer_Index;
      Direct_N    : Natural;
      Index       : Natural;
      S_Off       : Natural) return Unsigned_64
   is
   begin
      return Get_Offset_LE
        (Buf, Children_At + Buffer_Index (Index * S_Off + 1) - 1, S_Off);
   end Indirect_Child;

   procedure Decode_Id
     (Id     : Byte_Buffer;
      Info   : Header;
      S_Off  : Natural;
      S_Len  : Natural;
      Kind   : out Id_Kind;
      Off    : out Unsigned_64;
      Len    : out Unsigned_64;
      Data_At : out Buffer_Index;
      Error  : out Error_Kind)
   is
      B0  : constant Unsigned_8 := Id (Id'First);
      Typ : constant Natural := Natural (Shift_Right (B0, 4) and 3);
      Off_W : constant Natural := Offset_Width (Info);
      Len_W : Natural;
   begin
      Kind := Managed;
      Off := 0;
      Len := 0;
      Data_At := Id'First;
      Error := Bad_Layout;

      if Id'Length /= Info.Id_Len then
         return;
      end if;
      if (B0 and 16#C0#) /= 0 then
         Error := Bad_Version;
         return;
      end if;

      if Typ = 0 then
         --  Managed: offset and length fields.
         if Info.Id_Len < 1 + Off_W + 1 then
            Error := Unsupported;
            return;
         end if;
         Len_W := Info.Id_Len - 1 - Off_W;
         if Len_W not in 1 .. 8 then
            Error := Unsupported;
            return;
         end if;
         Off := V2_Btree.Get_Var (Id, Id'First + 1, Off_W);
         Len := V2_Btree.Get_Var (Id, Id'First + 1 + Off_W, Len_W);
         if Len = 0 then
            return;
         end if;
         Kind := Managed;
         Error := None;
         return;
      elsif Typ = 2 then
         --  Tiny: object embedded in the ID.
         if Info.Id_Len <= 18 then
            Len := Unsigned_64 (B0 and 16#0F#) + 1;
            Data_At := Id'First + 1;
         else
            if Info.Id_Len < 3 then
               return;
            end if;
            Len := Unsigned_64
              (Shift_Left (Unsigned_16 (B0 and 16#0F#), 8)
               or Unsigned_16 (Id (Id'First + 1))) + 1;
            Data_At := Id'First + 2;
         end if;
         if Natural (Data_At - Id'First) + Natural (Len) > Info.Id_Len then
            return;
         end if;
         Kind := Tiny;
         Error := None;
         return;
      elsif Typ = 1 then
         --  Huge: direct if the ID can hold address and length,
         --  otherwise indirect through the huge-object B-tree.
         if Info.Id_Len >= 1 + S_Off + S_Len then
            Off := Get_Offset_LE (Id, Id'First + 1, S_Off);
            Len := Get_Offset_LE (Id, Id'First + 1 + S_Off, S_Len);
            if Len = 0 then
               return;
            end if;
            Kind := Huge_Direct;
            Error := None;
            return;
         elsif Info.Id_Len >= 2 and then Info.Id_Len - 1 <= 8 then
            Off := V2_Btree.Get_Var
              (Id, Id'First + 1, Info.Id_Len - 1);
            Kind := Huge_Indirect;
            Error := None;
            return;
         else
            Error := Unsupported;
            return;
         end if;
      else
         Error := Unsupported;
         return;
      end if;
   end Decode_Id;

end Hdf5_Spot.Fractal_Heap;
