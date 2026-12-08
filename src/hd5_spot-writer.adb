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

end Hd5_Spot.Writer;
