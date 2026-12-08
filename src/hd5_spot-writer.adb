--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hd5_Spot.Writer is

   function Pad8 (N : Natural) return Natural is
     ((N + 7) / 8 * 8)
   with
     Pre => N <= 4096,
     Post => Pad8'Result >= N and then Pad8'Result <= N + 7;

   --  Message header (type, size, zero flags) then the body bytes
   --  from Image (1-based, Body_Len, already padded to a multiple
   --  of 8 by the caller) with zero padding. Advances Last past
   --  the aligned message. Stored sizes include padding.
   procedure Emit_Message
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      M_Type   : Unsigned_16;
      Image    : Byte_Buffer;
      Body_Len : Natural;
      Error    : out Error_Kind)
   is
      Start : Natural;
      Need  : Natural;
   begin
      Error := No_Space;
      if Body_Len > Image'Length
        or else Body_Len > 4096
        or else Body_Len mod 8 /= 0
      then
         return;
      end if;
      Need := 8 + Body_Len;
      if Need > Buf'Length or else Last > Buf'Last - Need then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 4 .. Need - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Put_U16_LE (Buf, Buffer_Index (Start), M_Type);
      Put_U16_LE (Buf, Buffer_Index (Start + 2), Unsigned_16 (Body_Len));
      for I in 1 .. Body_Len loop
         Buf (Buffer_Index (Start + 8 + (I - 1))) :=
           Image (Image'First + (I - 1));
      end loop;
      Last := Start + Need - 1;
      Error := None;
   end Emit_Message;

   procedure Plan_Dataset_File
     (Name_Len : Natural;
      Rank     : Natural;
      Dims     : Dim_Array;
      D_Class  : Unsigned_8;
      D_Flags  : Unsigned_8;
      D_Size   : Natural;
      Data_Len : Unsigned_64;
      Layout   : out File_Layout;
      Error    : out Error_Kind)
   is
      Total   : Unsigned_64 := 1;
      DL      : Unsigned_64;
      SegN    : Natural;
      HdrN    : Natural;
      Ds_Body : Natural;
      Dt_Body : Natural;
   begin
      Layout :=
        (Root_Addr => 0, Btree_Addr => 0, Snod_Addr => 0,
         Heap_Addr => 0, Heap_Seg => 0, Heap_Seg_Len => 0,
         Dset_Addr => 0, Data_Addr => 0, Data_Size => 0,
         Eof_At => 0, Meta_End => 0);
      Error := Bad_Layout;

      if Name_Len = 0 or else Name_Len > 256 then
         return;
      end if;
      if Rank not in 1 .. Max_Dims then
         return;
      end if;
      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Dims (D) = 0 then
            return;
         end if;
      end loop;

      Error := Unsupported;
      if D_Class /= Class_Fixed_Point
        and then D_Class /= Class_Floating
      then
         return;
      end if;
      if D_Class = Class_Floating then
         if D_Size /= 4 and then D_Size /= 8 then
            return;
         end if;
         if D_Flags /= Order_Float_LE then
            return;
         end if;
      else
         if D_Size not in 1 | 2 | 4 | 8 then
            return;
         end if;
         if D_Flags /= Order_Signed_LE
           and then D_Flags /= Order_Unsigned_LE
         then
            return;
         end if;
      end if;

      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Total > Unsigned_64'Last / Dims (D) then
            return;
         end if;
         Total := Total * Dims (D);
      end loop;
      if Total > Unsigned_64'Last / Unsigned_64 (D_Size) then
         return;
      end if;
      DL := Total * Unsigned_64 (D_Size);

      Error := Bad_Layout;
      if DL /= Data_Len then
         return;
      end if;

      --  Fixed part sizes (every component a multiple of 8, so all
      --  addresses stay aligned with no padding between blocks).
      SegN := 8 + Pad8 (Name_Len + 1) + 16;
      Ds_Body := 8 + Rank * 8;
      Dt_Body := (if D_Class = Class_Floating then 24 else 16);
      HdrN := 16 + (8 + Ds_Body) + (8 + Dt_Body) + (8 + 24);
      Layout :=
        (Root_Addr   => 48,
         Btree_Addr  => 88,
         Snod_Addr   => File_Offset (88 + Btree_1_Size),
         Heap_Addr   => File_Offset (88 + Btree_1_Size + Snod_1_Size),
         Heap_Seg    => File_Offset
           (88 + Btree_1_Size + Snod_1_Size + 32),
         Heap_Seg_Len => SegN,
         Dset_Addr   => File_Offset
           (88 + Btree_1_Size + Snod_1_Size + 32)
           + File_Offset (SegN),
         Data_Addr   => File_Offset
           (88 + Btree_1_Size + Snod_1_Size + 32)
           + File_Offset (SegN)
           + File_Offset (HdrN),
         Data_Size   => DL,
         Eof_At      => 0,
         Meta_End    => 0);
      if Layout.Data_Addr > Unsigned_64'Last - DL then
         Error := Bad_Offset;
         Layout.Data_Addr := 0;
         return;
      end if;
      Layout.Eof_At := Layout.Data_Addr + DL;
      Layout.Meta_End := Layout.Data_Addr;
      Error := None;
   end Plan_Dataset_File;

   procedure Encode_Superblock
     (Buf     : in out Byte_Buffer;
      Last    : in out Natural;
      Eof_At  : File_Offset;
      Root_At : File_Offset;
      Error   : out Error_Kind)
   is
      Start : Natural;
      Sum   : Unsigned_32;
   begin
      Error := No_Space;
      if 48 > Buf'Length or else Last > Buf'Last - 48 then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. 47 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      for I in 1 .. Signature_Size loop
         Buf (Buffer_Index (Start + I - 1)) := Signature (I);
      end loop;
      Buf (Buffer_Index (Start + 8)) := Write_Version;
      Buf (Buffer_Index (Start + 9)) := 8;
      Buf (Buffer_Index (Start + 10)) := 8;
      --  Base address (12..19) stays zero; extension (20..27) stays
      --  undefined (all ones) below.
      for I in 20 .. 27 loop
         Buf (Buffer_Index (Start + I)) := 16#FF#;
      end loop;
      Put_U64_LE (Buf, Buffer_Index (Start + 28), Eof_At);
      Put_U64_LE (Buf, Buffer_Index (Start + 36), Root_At);
      Sum :=
        Jenkins_Lookup3 (Buf (Buffer_Index (Start) ..
          Buffer_Index (Start + 43)));
      Put_U32_LE (Buf, Buffer_Index (Start + 44), Sum);
      Last := Start + 47;
      Error := None;
   end Encode_Superblock;

   procedure Encode_Group_Header
     (Buf        : in out Byte_Buffer;
      Last       : in out Natural;
      Btree_Addr : File_Offset;
      Heap_Addr  : File_Offset;
      Error      : out Error_Kind)
   is
      Start : Natural;
   begin
      Error := No_Space;
      if 40 > Buf'Length or else Last > Buf'Last - 40 then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. 39 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 1;
      Put_U16_LE (Buf, Buffer_Index (Start + 2), 1);
      Put_U32_LE (Buf, Buffer_Index (Start + 4), 1);
      Put_U32_LE (Buf, Buffer_Index (Start + 8), 24);
      Put_U16_LE (Buf, Buffer_Index (Start + 16), Msg_Symbol_Table);
      Put_U16_LE (Buf, Buffer_Index (Start + 18), 16);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 24), Btree_Addr, Write_Offset_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 32), Heap_Addr, Write_Offset_Size);
      Last := Start + 39;
      Error := None;
   end Encode_Group_Header;

   procedure Encode_Btree_1
     (Buf       : in out Byte_Buffer;
      Last      : in out Natural;
      Snod_Addr : File_Offset;
      Name_Off  : Unsigned_64;
      Error     : out Error_Kind)
   is
      Start : Natural;
   begin
      Error := No_Space;
      if Btree_1_Size > Buf'Length or else Last > Buf'Last - Btree_1_Size then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. Btree_1_Size - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 16#54#;
      Buf (Buffer_Index (Start + 1)) := 16#52#;
      Buf (Buffer_Index (Start + 2)) := 16#45#;
      Buf (Buffer_Index (Start + 3)) := 16#45#;
      Put_U16_LE (Buf, Buffer_Index (Start + 6), 1);
      Put_U64_LE (Buf, Buffer_Index (Start + 8), Unsigned_64'Last);
      Put_U64_LE (Buf, Buffer_Index (Start + 16), Unsigned_64'Last);
      Put_U64_LE (Buf, Buffer_Index (Start + 24), 0);
      Put_U64_LE (Buf, Buffer_Index (Start + 32), Snod_Addr);
      Put_U64_LE (Buf, Buffer_Index (Start + 40), Name_Off);
      Last := Start + Btree_1_Size - 1;
      Error := None;
   end Encode_Btree_1;

   procedure Encode_Snod_1
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Name_Off : Unsigned_64;
      Hdr_Addr : File_Offset;
      Error    : out Error_Kind)
   is
      Start : Natural;
   begin
      Error := No_Space;
      if Snod_1_Size > Buf'Length
        or else Last > Buf'Last - Snod_1_Size
      then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. Snod_1_Size - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 16#53#;
      Buf (Buffer_Index (Start + 1)) := 16#4E#;
      Buf (Buffer_Index (Start + 2)) := 16#4F#;
      Buf (Buffer_Index (Start + 3)) := 16#44#;
      Buf (Buffer_Index (Start + 4)) := 1;
      Put_U16_LE (Buf, Buffer_Index (Start + 6), 1);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 8), Name_Off, Write_Offset_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 16), Hdr_Addr, Write_Offset_Size);
      Last := Start + Snod_1_Size - 1;
      Error := None;
   end Encode_Snod_1;

   procedure Encode_Heap
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Name     : String;
      Seg_Addr : File_Offset;
      Error    : out Error_Kind)
   is
      Start  : Natural;
      SegN   : Natural;
      Data_N : Unsigned_64;
   begin
      Error := Bad_Layout;
      if Name'Length = 0 or else Name'Length > 256 then
         return;
      end if;
      for I in 1 .. Name'Length loop
         if Name (Name'First + (I - 1)) = Character'Val (0) then
            return;
         end if;
      end loop;

      Error := No_Space;
      SegN := 8 + Pad8 (Name'Length + 1) + 16;
      if 32 + SegN > Buf'Length or else Last > Buf'Last - (32 + SegN) then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. 32 + SegN - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 16#48#;
      Buf (Buffer_Index (Start + 1)) := 16#45#;
      Buf (Buffer_Index (Start + 2)) := 16#41#;
      Buf (Buffer_Index (Start + 3)) := 16#50#;
      Data_N := Unsigned_64 (SegN);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 8), Data_N, Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 16), Unsigned_64 (SegN - 16),
         Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 24), Seg_Addr, Write_Offset_Size);
      for I in 1 .. Name'Length loop
         Buf (Buffer_Index (Start + 32 + 8 + (I - 1))) :=
           Unsigned_8 (Character'Pos (Name (Name'First + (I - 1))));
      end loop;
      --  Free block: next offset 1 (last), size covering itself.
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 32 + SegN - 16), 1,
         Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 32 + SegN - 8), 16,
         Write_Length_Size);
      Last := Start + 32 + SegN - 1;
      Error := None;
   end Encode_Heap;

   procedure Encode_Dataset_Header
     (Buf       : in out Byte_Buffer;
      Last      : in out Natural;
      Rank      : Natural;
      Dims      : Dim_Array;
      D_Class   : Unsigned_8;
      D_Flags   : Unsigned_8;
      D_Size    : Natural;
      Data_Addr : File_Offset;
      Data_Size : Unsigned_64;
      Error     : out Error_Kind)
   is
      Space : Byte_Buffer (1 .. 8 + 8 * Max_Dims) := [others => 0];
      Ts    : Natural;
      Ds    : Natural;
      Total : Natural;
      E     : Error_Kind;
   begin
      Error := Bad_Layout;
      if Rank not in 1 .. Max_Dims then
         return;
      end if;
      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Dims (D) = 0 then
            return;
         end if;
      end loop;

      Error := Unsupported;
      if D_Class /= Class_Fixed_Point
        and then D_Class /= Class_Floating
      then
         return;
      end if;
      if D_Class = Class_Floating then
         if D_Size /= 4 and then D_Size /= 8 then
            return;
         end if;
         if D_Flags /= Order_Float_LE then
            return;
         end if;
         Ts := 24;
      else
         if D_Size not in 1 | 2 | 4 | 8 then
            return;
         end if;
         if D_Flags /= Order_Signed_LE
           and then D_Flags /= Order_Unsigned_LE
         then
            return;
         end if;
         Ts := 16;
      end if;

      Ds := 8 + Rank * 8;
      Total := 16 + (8 + Ds) + (8 + Ts) + (8 + 24);
      if Total > 4096 then
         Error := Unsupported;
         return;
      end if;

      Error := No_Space;
      if Total > Buf'Length or else Last > Buf'Last - Total then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;

      --  v1 prefix: version 1, three messages, refcount 1.
      declare
         Base : constant Natural := Last + 1;
      begin
         for I in 0 .. 15 loop
            Buf (Buffer_Index (Base + I)) := 0;
         end loop;
         Buf (Buffer_Index (Base)) := 1;
         Put_U16_LE (Buf, Buffer_Index (Base + 2), 3);
         Put_U32_LE (Buf, Buffer_Index (Base + 4), 1);
         Put_U32_LE
           (Buf, Buffer_Index (Base + 8), Unsigned_32 (Total - 16));
         Last := Base + 15;
      end;

      --  Dataspace v1 without maxima: current sizes only.
      Space (1) := 1;
      Space (2) := Unsigned_8 (Rank);
      for D in 1 .. Rank loop
         Put_Offset_LE
           (Space, Buffer_Index (9 + (D - 1) * 8),
            Dims (D), Write_Length_Size);
      end loop;
      Emit_Message (Buf, Last, Msg_Dataspace, Space (1 .. Ds), Ds, E);
      if E /= None then
         Error := E;
         return;
      end if;

      --  Datatype: class/version, order, size, properties. The image
      --  is padded to a multiple of 8; stored sizes count padding.
      declare
         Field : Byte_Buffer (1 .. 24) := [others => 0];
         Blen : constant Natural :=
           (if D_Class = Class_Floating then 24 else 16);
      begin
         Field (1) := 16#10# or D_Class;
         Field (2) := D_Flags;
         Put_U32_LE (Field, 5, Unsigned_32 (D_Size));
         if D_Class = Class_Floating then
            --  Bytes 2-3 carry precision - 1 (sign position 31/63,
            --  the HDF5 float norm; h5py/h5import emit it).
            Put_U16_LE (Field, 3, Unsigned_16 (D_Size * 8 - 1));
            Put_U16_LE (Field, 11, Unsigned_16 (D_Size * 8));
            if D_Size = 8 then
               Field (13) := 52;
               Field (14) := 11;
               Field (16) := 52;
               Put_U32_LE (Field, 17, 1023);
            else
               Field (13) := 23;
               Field (14) := 8;
               Field (16) := 23;
               Put_U32_LE (Field, 17, 127);
            end if;
         else
            Put_U16_LE (Field, 11, Unsigned_16 (D_Size * 8));
         end if;
         Emit_Message (Buf, Last, Msg_Datatype, Field, Blen, E);
         if E /= None then
            Error := E;
            return;
         end if;
      end;

      --  Contiguous layout v3: version, class, address, size.
      declare
         Field : Byte_Buffer (1 .. 24) := [others => 0];
      begin
         Field (1) := 3;
         Field (2) := Layout_Contiguous;
         Put_Offset_LE (Field, 3, Data_Addr, Write_Offset_Size);
         Put_Offset_LE (Field, 11, Data_Size, Write_Length_Size);
         Emit_Message (Buf, Last, Msg_Data_Layout, Field, 24, E);
         if E /= None then
            Error := E;
            return;
         end if;
      end;

      Error := None;
   end Encode_Dataset_Header;

   function Valid_Path_Bytes (T : Path_Bytes; L : Natural) return Boolean is
      Depth : Natural := 1;
      Comp  : Natural := 0;
   begin
      if L = 0 or else L > Max_Write_Path then
         return False;
      end if;
      if T (1) = Unsigned_8 (Character'Pos ('/'))
        or else T (L) = Unsigned_8 (Character'Pos ('/'))
      then
         return False;
      end if;
      for I in 1 .. Max_Write_Path loop
         exit when I > L;
         if T (I) = 0 then
            return False;
         elsif T (I) = Unsigned_8 (Character'Pos ('/')) then
            if Comp = 0 or else Comp > 255 then
               return False;
            end if;
            Comp := 0;
            Depth := Depth + 1;
            if Depth > 8 then
               return False;
            end if;
            if I + 1 <= L
              and then T (I + 1) = Unsigned_8 (Character'Pos ('/'))
            then
               return False;
            end if;
         else
            Comp := Comp + 1;
            if Comp > 255 then
               return False;
            end if;
         end if;
      end loop;
      if Comp = 0 then
         return False;
      end if;
      return True;
   end Valid_Path_Bytes;

   function Path_Less (A : Path_Bytes; LA : Natural;
                       B : Path_Bytes; LB : Natural) return Boolean is
   begin
      for I in 1 .. Max_Write_Path loop
         exit when I > LA or else I > LB;
         if A (I) < B (I) then
            return True;
         elsif A (I) > B (I) then
            return False;
         end if;
      end loop;
      return LA < LB;
   end Path_Less;

   function Path_Equal (A : Path_Bytes; LA : Natural;
                        B : Path_Bytes; LB : Natural) return Boolean is
   begin
      if LA /= LB then
         return False;
      end if;
      for I in 1 .. Max_Write_Path loop
         exit when I > LA;
         if A (I) /= B (I) then
            return False;
         end if;
      end loop;
      return True;
   end Path_Equal;

   procedure Split_Parent (P : Path_Bytes; L : Natural;
                           PL : out Natural; LS : out Natural;
                           LL : out Natural) is
      Cut : Natural := 0;
   begin
      PL := 0;
      LS := 1;
      LL := L;
      for I in 1 .. Max_Write_Path loop
         exit when I > L;
         if P (I) = Unsigned_8 (Character'Pos ('/')) then
            Cut := I;
         end if;
      end loop;
      if Cut = 0 then
         PL := 0;
         LS := 1;
         LL := L;
      else
         PL := Cut - 1;
         LS := Cut + 1;
         LL := L - Cut;
      end if;
   end Split_Parent;

   function Last_Equal (A : Path_Bytes; LA : Natural; AS : Natural;
                        B : Path_Bytes; LB : Natural; BS : Natural)
                        return Boolean is
      LL : Natural;
   begin
      if LA < AS or else LB < BS then
         return False;
      end if;
      LL := LA - AS + 1;
      if LL /= LB - BS + 1 then
         return False;
      end if;
      for I in 0 .. Max_Write_Path - 1 loop
         exit when I >= LL;
         if A (AS + I) /= B (BS + I) then
            return False;
         end if;
      end loop;
      return True;
   end Last_Equal;

   function Last_Less (A : Path_Bytes; LA : Natural; AS : Natural;
                       B : Path_Bytes; LB : Natural; BS : Natural)
                       return Boolean is
      LLA : constant Natural := (if LA >= AS then LA - AS + 1 else 0);
      LLB : constant Natural := (if LB >= BS then LB - BS + 1 else 0);
   begin
      for I in 0 .. Max_Write_Path - 1 loop
         exit when I >= LLA or else I >= LLB;
         if A (AS + I) < B (BS + I) then
            return True;
         elsif A (AS + I) > B (BS + I) then
            return False;
         end if;
      end loop;
      return LLA < LLB;
   end Last_Less;

   procedure Plan_Multi_File
     (N_Groups    : Natural;
      Group_Paths : Group_In_Array;
      N_Datasets  : Natural;
      Datasets    : Dataset_In_Array;
      Layout      : out Multi_Layout;
      Error       : out Error_Kind)
   is
      GTab : Group_In_Array;
      NG   : Natural := 1;
      DTab : Dataset_In_Array;
      Num_D : Natural := 0;
      --  Per-group children (names + kind/index), then heap offsets.
      Cnt  : array (1 .. Max_Write_Groups) of Natural;
      CNam : array (1 .. Max_Write_Groups, 1 .. Snod_Links) of Path_Bytes;
      CNamL: array (1 .. Max_Write_Groups, 1 .. Snod_Links) of Natural;
      CIsG : array (1 .. Max_Write_Groups, 1 .. Snod_Links) of Boolean;
      CIdx : array (1 .. Max_Write_Groups, 1 .. Snod_Links) of Natural;
      SegL : array (1 .. Max_Write_Groups) of Natural;
      HdrN : array (1 .. Max_Write_Datasets) of Natural;
      Cur  : Unsigned_64 := 48;
      TmpG : Group_In;
      TmpD : Dataset_In;
   begin
      for G in 1 .. Max_Write_Groups loop
         Cnt (G) := 0;
         SegL (G) := 0;
         for C in 1 .. Snod_Links loop
            CNam (G, C) := [others => 0];
            CNamL (G, C) := 0;
            CIsG (G, C) := False;
            CIdx (G, C) := 0;
         end loop;
      end loop;
      for D in 1 .. Max_Write_Datasets loop
         HdrN (D) := 0;
      end loop;
      for G in Layout.Groups'Range loop
         Layout.Groups (G) :=
           (Header_Addr => 0, Btree_Addr => 0, Snod_Addr => 0,
            Heap_Addr => 0, Heap_Seg => 0, Heap_Seg_Len => 0,
            N_Links => 0,
            Links => [others =>
              (Name_Len => 0, Name => [others => 0],
               Heap_Off => 0, Child_Addr => 0,
               Is_Group => False, Child_Btree => 0,
               Child_Heap => 0)]);
      end loop;
      for D in Layout.Datasets'Range loop
         Layout.Datasets (D) :=
           (Path_Len => 0, Path => [others => 0],
            Header_Addr => 0, Header_Size => 0,
            Data_Addr => 0, Data_Size => 0);
      end loop;
      Layout.N_Groups := 0;
      Layout.N_Datasets := 0;
      Layout.Eof_At := 0;
      Layout.Meta_End := 0;
      Error := Bad_Layout;

      if N_Groups > Max_Write_Groups
        or else N_Datasets > Max_Write_Datasets
      then
         Error := Unsupported;
         return;
      end if;
      if N_Groups = 0 and then N_Datasets = 0 then
         return;
      end if;

      --  Validate explicit groups.
      for I in 1 .. Max_Write_Groups loop
         exit when I > N_Groups;
         if Group_Paths (I).Len = 0
           or else Group_Paths (I).Len > Max_Write_Path
         then
            return;
         end if;
         if not Valid_Path_Bytes (Group_Paths (I).Text,
                                  Group_Paths (I).Len)
         then
            return;
         end if;
      end loop;
      --  Duplicates among explicit groups are malformed.
      for I in 1 .. Max_Write_Groups loop
         exit when I > N_Groups;
         for J in 1 .. Max_Write_Groups loop
            exit when J > N_Groups;
            if J > I
              and then Path_Equal (Group_Paths (I).Text,
                                    Group_Paths (I).Len,
                                    Group_Paths (J).Text,
                                    Group_Paths (J).Len)
            then
               return;
            end if;
         end loop;
      end loop;

      --  Validate datasets (headers mirror the single-file planner).
      for I in 1 .. Max_Write_Datasets loop
         exit when I > N_Datasets;
         if Datasets (I).Path_Len = 0
           or else Datasets (I).Path_Len > Max_Write_Path
         then
            return;
         end if;
         if not Valid_Path_Bytes (Datasets (I).Path,
                                  Datasets (I).Path_Len)
         then
            return;
         end if;
         if Datasets (I).Rank not in 1 .. Max_Dims then
            return;
         end if;
         for D in 1 .. Max_Dims loop
            exit when D > Datasets (I).Rank;
            if Datasets (I).Dims (D) = 0 then
               return;
            end if;
         end loop;
         Error := Unsupported;
         if Datasets (I).D_Class /= Class_Fixed_Point
           and then Datasets (I).D_Class /= Class_Floating
         then
            return;
         end if;
         if Datasets (I).D_Class = Class_Floating then
            if Datasets (I).D_Size /= 4
              and then Datasets (I).D_Size /= 8
            then
               return;
            end if;
            if Datasets (I).D_Flags /= Order_Float_LE then
               return;
            end if;
         else
            if Datasets (I).D_Size not in 1 | 2 | 4 | 8 then
               return;
            end if;
            if Datasets (I).D_Flags /= Order_Signed_LE
              and then Datasets (I).D_Flags /= Order_Unsigned_LE
            then
               return;
            end if;
         end if;
         declare
            Total : Unsigned_64 := 1;
            DL    : Unsigned_64;
         begin
            for D in 1 .. Max_Dims loop
               exit when D > Datasets (I).Rank;
               if Total > Unsigned_64'Last / Datasets (I).Dims (D) then
                  return;
               end if;
               Total := Total * Datasets (I).Dims (D);
            end loop;
            if Total > Unsigned_64'Last
              / Unsigned_64 (Datasets (I).D_Size)
            then
               return;
            end if;
            DL := Total * Unsigned_64 (Datasets (I).D_Size);
            Error := Bad_Layout;
            if DL = 0 or else DL /= Datasets (I).Data_Len then
               return;
            end if;
         end;
      end loop;
      Error := Bad_Layout;

      --  Duplicate dataset paths are malformed.
      for I in 1 .. Max_Write_Datasets loop
         exit when I > N_Datasets;
         for J in 1 .. Max_Write_Datasets loop
            exit when J > N_Datasets;
            if J > I
              and then Path_Equal (Datasets (I).Path,
                                    Datasets (I).Path_Len,
                                    Datasets (J).Path,
                                    Datasets (J).Path_Len)
            then
               return;
            end if;
         end loop;
      end loop;
      --  A dataset path colliding with a group path is malformed.
      for I in 1 .. Max_Write_Datasets loop
         exit when I > N_Datasets;
         for J in 1 .. Max_Write_Groups loop
            exit when J > N_Groups;
            if Path_Equal (Datasets (I).Path,
                             Datasets (I).Path_Len,
                             Group_Paths (J).Text,
                             Group_Paths (J).Len)
            then
               return;
            end if;
         end loop;
      end loop;

      --  Group table: root plus explicit plus implicit parents.
      GTab (1) := (Len => 0, Text => [others => 0]);
      NG := 1;
      for I in 1 .. Max_Write_Groups loop
         exit when I > N_Groups;
         declare
            Found : Boolean := False;
         begin
            for K in 1 .. Max_Write_Groups loop
               exit when K > NG;
               if GTab (K).Len = Group_Paths (I).Len
                 and then Path_Equal (GTab (K).Text, GTab (K).Len,
                                        Group_Paths (I).Text,
                                        Group_Paths (I).Len)
               then
                  Found := True;
               end if;
            end loop;
            if not Found then
               if NG = Max_Write_Groups then
                  Error := Unsupported;
                  return;
               end if;
               NG := NG + 1;
               GTab (NG) := Group_Paths (I);
            end if;
            --  Implicit parents of this explicit group.
            declare
               L : Natural := Group_Paths (I).Len;
            begin
               for C in 1 .. Max_Write_Path loop
                  exit when C > L;
                  if Group_Paths (I).Text (C)
                    = Unsigned_8 (Character'Pos ('/'))
                  then
                     declare
                        PL : Natural := C - 1;
                        Have : Boolean := False;
                     begin
                        for K in 1 .. Max_Write_Groups loop
                           exit when K > NG;
                           if GTab (K).Len = PL then
                              declare
                                 Same : Boolean := True;
                              begin
                                 for B in 1 .. Max_Write_Path loop
                                    exit when B > PL;
                                    if GTab (K).Text (B)
                                      /= Group_Paths (I).Text (B)
                                    then
                                       Same := False;
                                    end if;
                                 end loop;
                                 if Same then
                                    Have := True;
                                 end if;
                              end;
                           end if;
                        end loop;
                        if not Have then
                           if NG = Max_Write_Groups then
                              Error := Unsupported;
                              return;
                           end if;
                           NG := NG + 1;
                           GTab (NG).Len := PL;
                           for B in 1 .. Max_Write_Path loop
                              exit when B > PL;
                              GTab (NG).Text (B) :=
                                Group_Paths (I).Text (B);
                           end loop;
                           for B in PL + 1 .. Max_Write_Path loop
                              GTab (NG).Text (B) := 0;
                           end loop;
                        end if;
                     end;
                  end if;
               end loop;
            end;
         end;
      end loop;
      --  Implicit parents of datasets.
      for I in 1 .. Max_Write_Datasets loop
         exit when I > N_Datasets;
         declare
            PL, LS, LL : Natural;
         begin
            Split_Parent (Datasets (I).Path, Datasets (I).Path_Len,
                          PL, LS, LL);
            if PL > 0 then
               declare
                  Have : Boolean := False;
               begin
                  for K in 1 .. Max_Write_Groups loop
                     exit when K > NG;
                     if GTab (K).Len = PL then
                        declare
                           Same : Boolean := True;
                        begin
                           for B in 1 .. Max_Write_Path loop
                              exit when B > PL;
                              if GTab (K).Text (B)
                                /= Datasets (I).Path (B)
                              then
                                 Same := False;
                              end if;
                           end loop;
                           if Same then
                              Have := True;
                           end if;
                        end;
                     end if;
                  end loop;
                  if not Have then
                     if NG = Max_Write_Groups then
                        Error := Unsupported;
                        return;
                     end if;
                     NG := NG + 1;
                     GTab (NG).Len := PL;
                     for B in 1 .. Max_Write_Path loop
                        exit when B > PL;
                        GTab (NG).Text (B) := Datasets (I).Path (B);
                     end loop;
                     for B in PL + 1 .. Max_Write_Path loop
                        GTab (NG).Text (B) := 0;
                     end loop;
                  end if;
                  --  Deeper ancestors of that parent.
                  for C in 1 .. Max_Write_Path loop
                     exit when C > PL;
                     if Datasets (I).Path (C)
                       = Unsigned_8 (Character'Pos ('/'))
                     then
                        declare
                           AL : Natural := C - 1;
                           Have2 : Boolean := False;
                        begin
                           for K in 1 .. Max_Write_Groups loop
                              exit when K > NG;
                              if GTab (K).Len = AL then
                                 declare
                                    Same : Boolean := True;
                                 begin
                                    for B in 1 .. Max_Write_Path loop
                                       exit when B > AL;
                                       if GTab (K).Text (B)
                                         /= Datasets (I).Path (B)
                                       then
                                          Same := False;
                                       end if;
                                    end loop;
                                    if Same then
                                       Have2 := True;
                                    end if;
                                 end;
                              end if;
                           end loop;
                           if not Have2 then
                              if NG = Max_Write_Groups then
                                 Error := Unsupported;
                                 return;
                              end if;
                              NG := NG + 1;
                              GTab (NG).Len := AL;
                              for B in 1 .. Max_Write_Path loop
                                 exit when B > AL;
                                 GTab (NG).Text (B) :=
                                   Datasets (I).Path (B);
                              end loop;
                              for B in AL + 1 .. Max_Write_Path loop
                                 GTab (NG).Text (B) := 0;
                              end loop;
                           end if;
                        end;
                     end if;
                  end loop;
               end;
            end if;
         end;
      end loop;

      --  Sort groups (root "" first) and datasets by full path.
      for I in 1 .. Max_Write_Groups loop
         exit when I > NG;
         for J in 1 .. Max_Write_Groups loop
            exit when J > NG;
            if J > I
              and then Path_Less (GTab (J).Text, GTab (J).Len,
                                    GTab (I).Text, GTab (I).Len)
            then
               TmpG := GTab (I);
               GTab (I) := GTab (J);
               GTab (J) := TmpG;
            end if;
         end loop;
      end loop;
      Num_D := N_Datasets;
      for I in 1 .. Max_Write_Datasets loop
         exit when I > Num_D;
         DTab (I) := Datasets (I);
      end loop;
      for I in 1 .. Max_Write_Datasets loop
         exit when I > Num_D;
         for J in 1 .. Max_Write_Datasets loop
            exit when J > Num_D;
            if J > I
              and then Path_Less (DTab (J).Path, DTab (J).Path_Len,
                                    DTab (I).Path, DTab (I).Path_Len)
            then
               TmpD := DTab (I);
               DTab (I) := DTab (J);
               DTab (J) := TmpD;
            end if;
         end loop;
      end loop;

      --  Children per group (subgroups + datasets), sorted by name.
      for G in 1 .. Max_Write_Groups loop
         exit when G > NG;
         Cnt (G) := 0;
         --  Subgroups whose parent is G.
         for H in 1 .. Max_Write_Groups loop
            exit when H > NG;
            if H /= G then
               declare
                  PL, LS, LL : Natural;
               begin
                  Split_Parent (GTab (H).Text, GTab (H).Len, PL, LS, LL);
                  declare
                     Parent_Len : Natural := PL;
                     Is_Child : Boolean;
                  begin
                     if GTab (G).Len = 0 then
                        Is_Child := (Parent_Len = 0);
                     else
                        Is_Child := (Parent_Len = GTab (G).Len);
                        if Is_Child then
                           for B in 1 .. Max_Write_Path loop
                              exit when B > Parent_Len;
                              if GTab (H).Text (B) /= GTab (G).Text (B)
                              then
                                 Is_Child := False;
                              end if;
                           end loop;
                        end if;
                     end if;
                     if Is_Child then
                        if Cnt (G) = Snod_Links then
                           Error := Unsupported;
                           return;
                        end if;
                        Cnt (G) := Cnt (G) + 1;
                        CNamL (G, Cnt (G)) := LL;
                        for B in 1 .. Max_Write_Path loop
                           exit when B > LL;
                           CNam (G, Cnt (G)) (B) :=
                             GTab (H).Text (LS + B - 1);
                        end loop;
                        CIsG (G, Cnt (G)) := True;
                        CIdx (G, Cnt (G)) := H;
                     end if;
                  end;
               end;
            end if;
         end loop;
         --  Datasets whose parent is G.
         for D in 1 .. Max_Write_Datasets loop
            exit when D > Num_D;
            declare
               PL, LS, LL : Natural;
            begin
               Split_Parent (DTab (D).Path, DTab (D).Path_Len,
                             PL, LS, LL);
               declare
                  Is_Child : Boolean;
               begin
                  if GTab (G).Len = 0 then
                     Is_Child := (PL = 0);
                  else
                     Is_Child := (PL = GTab (G).Len);
                     if Is_Child then
                        for B in 1 .. Max_Write_Path loop
                           exit when B > PL;
                           if DTab (D).Path (B) /= GTab (G).Text (B)
                           then
                              Is_Child := False;
                           end if;
                        end loop;
                     end if;
                  end if;
                  if Is_Child then
                     if Cnt (G) = Snod_Links then
                        Error := Unsupported;
                        return;
                     end if;
                     Cnt (G) := Cnt (G) + 1;
                     CNamL (G, Cnt (G)) := LL;
                     for B in 1 .. Max_Write_Path loop
                        exit when B > LL;
                        CNam (G, Cnt (G)) (B) :=
                          DTab (D).Path (LS + B - 1);
                     end loop;
                     CIsG (G, Cnt (G)) := False;
                     CIdx (G, Cnt (G)) := D;
                  end if;
               end;
            end;
         end loop;
         --  Empty non-root groups are allowed (h5py norm: explicit
         --  empty groups persist); root may be empty only when
         --  datasets exist elsewhere (validated by counts below).
         --  Sort children by name bytes.
         for A in 1 .. Snod_Links loop
            exit when A > Cnt (G);
            for B in 1 .. Snod_Links loop
               exit when B > Cnt (G);
               if B > A
                 and then Last_Less (CNam (G, B), CNamL (G, B), 1,
                                      CNam (G, A), CNamL (G, A), 1)
               then
                  declare
                     TL : Natural := CNamL (G, A);
                     TB : Path_Bytes := CNam (G, A);
                     KG : Boolean := CIsG (G, A);
                     KI : Natural := CIdx (G, A);
                  begin
                     CNamL (G, A) := CNamL (G, B);
                     CNam (G, A) := CNam (G, B);
                     CIsG (G, A) := CIsG (G, B);
                     CIdx (G, A) := CIdx (G, B);
                     CNamL (G, B) := TL;
                     CNam (G, B) := TB;
                     CIsG (G, B) := KG;
                     CIdx (G, B) := KI;
                  end;
               end if;
            end loop;
         end loop;
         --  Duplicate names within a group are malformed.
         for A in 1 .. Snod_Links loop
            exit when A > Cnt (G);
            for B in 1 .. Snod_Links loop
               exit when B > Cnt (G);
               if B > A
                 and then CNamL (G, A) = CNamL (G, B)
                 and then Last_Equal (CNam (G, A), CNamL (G, A), 1,
                                        CNam (G, B), CNamL (G, B), 1)
               then
                  Error := Bad_Layout;
                  return;
               end if;
            end loop;
         end loop;
         if Cnt (G) = 0 then
            Error := Unsupported;
            return;
         end if;
      end loop;

      --  Heap segments and offsets.
      for G in 1 .. Max_Write_Groups loop
         exit when G > NG;
         declare
            Seg : Natural := 8 + 16;
         begin
            for C in 1 .. Snod_Links loop
               exit when C > Cnt (G);
               Seg := Seg + Pad8 (CNamL (G, C) + 1);
               if Seg > 4_096 then
                  Error := Unsupported;
                  return;
               end if;
            end loop;
            SegL (G) := Seg;
         end;
      end loop;

      --  Dataset header sizes.
      for D in 1 .. Max_Write_Datasets loop
         exit when D > Num_D;
         declare
            Ds : Natural := 8 + DTab (D).Rank * 8;
            Ts : Natural :=
              (if DTab (D).D_Class = Class_Floating then 24 else 16);
         begin
            HdrN (D) := 16 + (8 + Ds) + (8 + Ts) + (8 + 24);
            if HdrN (D) > 4_096 then
               Error := Unsupported;
               return;
            end if;
         end;
      end loop;

      --  Address assignment.
      Cur := 48;
      for G in 1 .. Max_Write_Groups loop
         exit when G > NG;
         Layout.Groups (G).Header_Addr := Cur;
         if Cur > Unsigned_64'Last - 40 then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + 40;
         Layout.Groups (G).Btree_Addr := Cur;
         if Cur > Unsigned_64'Last - Unsigned_64 (Btree_1_Size) then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + Unsigned_64 (Btree_1_Size);
         Layout.Groups (G).Snod_Addr := Cur;
         if Cur > Unsigned_64'Last - Unsigned_64 (Snod_1_Size) then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + Unsigned_64 (Snod_1_Size);
         Layout.Groups (G).Heap_Addr := Cur;
         if Cur > Unsigned_64'Last - 32 then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + 32;
         Layout.Groups (G).Heap_Seg := Cur;
         Layout.Groups (G).Heap_Seg_Len := SegL (G);
         if Cur > Unsigned_64'Last - Unsigned_64 (SegL (G)) then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + Unsigned_64 (SegL (G));
         Layout.Groups (G).N_Links := Cnt (G);
      end loop;
      for D in 1 .. Max_Write_Datasets loop
         exit when D > Num_D;
         Layout.Datasets (D).Path_Len := DTab (D).Path_Len;
         Layout.Datasets (D).Path := DTab (D).Path;
         Layout.Datasets (D).Header_Addr := Cur;
         Layout.Datasets (D).Header_Size := HdrN (D);
         if Cur > Unsigned_64'Last - Unsigned_64 (HdrN (D)) then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + Unsigned_64 (HdrN (D));
         Layout.Datasets (D).Data_Size := DTab (D).Data_Len;
      end loop;
      Layout.Meta_End := Cur;
      if Layout.Meta_End > Unsigned_64 (Max_Write_Meta) then
         Error := Unsupported;
         return;
      end if;
      for D in 1 .. Max_Write_Datasets loop
         exit when D > Num_D;
         Layout.Datasets (D).Data_Addr := Cur;
         if Cur > Unsigned_64'Last - DTab (D).Data_Len then
            Error := Bad_Offset;
            return;
         end if;
         Cur := Cur + DTab (D).Data_Len;
      end loop;
      Layout.Eof_At := Cur;
      Layout.N_Groups := NG;
      Layout.N_Datasets := Num_D;

      --  Fill links: heap offsets then child header addresses.
      for G in 1 .. Max_Write_Groups loop
         exit when G > NG;
         declare
            Off : Unsigned_64 := 8;
         begin
            for C in 1 .. Snod_Links loop
               exit when C > Cnt (G);
               Layout.Groups (G).Links (C).Name_Len := CNamL (G, C);
               Layout.Groups (G).Links (C).Name := CNam (G, C);
               Layout.Groups (G).Links (C).Heap_Off := Off;
               Off := Off + Unsigned_64 (Pad8 (CNamL (G, C) + 1));
               Layout.Groups (G).Links (C).Is_Group := CIsG (G, C);
               if CIsG (G, C) then
                  Layout.Groups (G).Links (C).Child_Addr :=
                    Layout.Groups (CIdx (G, C)).Header_Addr;
                  Layout.Groups (G).Links (C).Child_Btree :=
                    Layout.Groups (CIdx (G, C)).Btree_Addr;
                  Layout.Groups (G).Links (C).Child_Heap :=
                    Layout.Groups (CIdx (G, C)).Heap_Addr;
               else
                  Layout.Groups (G).Links (C).Child_Addr :=
                    Layout.Datasets (CIdx (G, C)).Header_Addr;
                  Layout.Groups (G).Links (C).Child_Btree := 0;
                  Layout.Groups (G).Links (C).Child_Heap := 0;
               end if;
            end loop;
            for C in Cnt (G) + 1 .. Snod_Links loop
               Layout.Groups (G).Links (C) :=
                 (Name_Len => 0, Name => [others => 0],
                  Heap_Off => 0, Child_Addr => 0,
                  Is_Group => False, Child_Btree => 0,
                  Child_Heap => 0);
            end loop;
         end;
      end loop;
      Error := None;
   end Plan_Multi_File;

   procedure Encode_Snod_N
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Links    : Child_Array;
      N_Links  : Natural;
      Error    : out Error_Kind)
   is
      Start : Natural;
   begin
      Error := No_Space;
      if N_Links not in 1 .. Snod_Links then
         Error := Bad_Layout;
         return;
      end if;
      if Snod_1_Size > Buf'Length
        or else Last > Buf'Last - Snod_1_Size
      then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      null;
      Start := Last + 1;
      for I in 0 .. Snod_1_Size - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 16#53#;
      Buf (Buffer_Index (Start + 1)) := 16#4E#;
      Buf (Buffer_Index (Start + 2)) := 16#4F#;
      Buf (Buffer_Index (Start + 3)) := 16#44#;
      Buf (Buffer_Index (Start + 4)) := 1;
      Put_U16_LE (Buf, Buffer_Index (Start + 6), Unsigned_16 (N_Links));
      for I in 1 .. Snod_Links loop
         exit when I > N_Links;
         Put_Offset_LE
           (Buf, Buffer_Index (Start + 8 + (I - 1) * 40),
            Links (I).Heap_Off, Write_Offset_Size);
         Put_Offset_LE
           (Buf, Buffer_Index (Start + 16 + (I - 1) * 40),
            Links (I).Child_Addr, Write_Offset_Size);
         if Links (I).Is_Group then
            --  Entry base is Start+8+(I-1)*40: cache type at
            --  +16, B-tree at +24, heap at +32 (HDF5 group-link
            --  norm; dataset links stay cache type 0).
            Put_U32_LE
              (Buf, Buffer_Index (Start + 24 + (I - 1) * 40), 1);
            Put_Offset_LE
              (Buf, Buffer_Index (Start + 32 + (I - 1) * 40),
               Links (I).Child_Btree, Write_Offset_Size);
            Put_Offset_LE
              (Buf, Buffer_Index (Start + 40 + (I - 1) * 40),
               Links (I).Child_Heap, Write_Offset_Size);
         end if;
      end loop;
      Last := Start + Snod_1_Size - 1;
      Error := None;
   end Encode_Snod_N;

   procedure Encode_Heap_Multi
     (Buf      : in out Byte_Buffer;
      Last     : in out Natural;
      Links    : Child_Array;
      N_Links  : Natural;
      Seg_Addr : File_Offset;
      Seg_Len  : Natural;
      Error    : out Error_Kind)
   is
      Start  : Natural;
      Expect : Natural;
      Off    : Natural;
   begin
      Error := Bad_Layout;
      if N_Links not in 1 .. Snod_Links then
         return;
      end if;
      if Seg_Len not in 32 .. 4_096 then
         return;
      end if;
      for I in 1 .. Snod_Links loop
         exit when I > N_Links;
         if Links (I).Name_Len = 0
           or else Links (I).Name_Len > Max_Write_Path
         then
            return;
         end if;
         for B in 1 .. Links (I).Name_Len loop
            if Links (I).Name (B) = 0
              or else Links (I).Name (B)
                = Unsigned_8 (Character'Pos ('/'))
            then
               return;
            end if;
         end loop;
      end loop;
      Expect := 8 + 16;
      for I in 1 .. Snod_Links loop
         exit when I > N_Links;
         Expect := Expect + Pad8 (Links (I).Name_Len + 1);
         if Expect > 4_096 then
            Error := Unsupported;
            return;
         end if;
      end loop;
      if Expect /= Seg_Len then
         return;
      end if;

      Error := No_Space;
      if 32 + Seg_Len > Buf'Length
        or else Last > Buf'Last - (32 + Seg_Len)
      then
         return;
      end if;
      if Last + 1 < Buf'First then
         Error := Bad_Offset;
         return;
      end if;
      Start := Last + 1;
      for I in 0 .. 32 + Seg_Len - 1 loop
         Buf (Buffer_Index (Start + I)) := 0;
      end loop;
      Buf (Buffer_Index (Start)) := 16#48#;
      Buf (Buffer_Index (Start + 1)) := 16#45#;
      Buf (Buffer_Index (Start + 2)) := 16#41#;
      Buf (Buffer_Index (Start + 3)) := 16#50#;
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 8), Unsigned_64 (Seg_Len),
         Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 16), Unsigned_64 (Seg_Len - 16),
         Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 24), Seg_Addr, Write_Offset_Size);
      Off := 8;
      for I in 1 .. Snod_Links loop
         exit when I > N_Links;
         if Unsigned_64 (Off) /= Links (I).Heap_Off then
            Error := Bad_Layout;
            return;
         end if;
         for B in 1 .. Links (I).Name_Len loop
            Buf (Buffer_Index (Start + 32 + Off + (B - 1))) :=
              Links (I).Name (B);
         end loop;
         Off := Off + Pad8 (Links (I).Name_Len + 1);
      end loop;
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 32 + Seg_Len - 16), 1,
         Write_Length_Size);
      Put_Offset_LE
        (Buf, Buffer_Index (Start + 32 + Seg_Len - 8), 16,
         Write_Length_Size);
      Last := Start + 32 + Seg_Len - 1;
      Error := None;
   end Encode_Heap_Multi;

end Hd5_Spot.Writer;
