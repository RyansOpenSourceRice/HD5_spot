--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

with Hdf5_Spot.Object_Header;

package body Hdf5_Spot.Extensible_Array is

   function Get_LE_Var
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Width : Natural) return Unsigned_64
   with
     Pre => Width in 1 .. 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Width) - 1 <= Buf'Last
   is
      R : Unsigned_64 := 0;
      P : Buffer_Index := Pos;
   begin
      for I in 0 .. Width - 1 loop
         pragma Loop_Invariant (Natural (P) = Natural (Pos) + I);
         R := R or Shift_Left (Unsigned_64 (Buf (P)), 8 * I);
         exit when I = Width - 1;
         P := P + 1;
      end loop;
      return R;
   end Get_LE_Var;

   function Is_Pow2 (N : Unsigned_64) return Boolean is
     (N >= 1 and then (N and (N - 1)) = 0);

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header_Info;
      Error : out Error_Kind)
   is
      Total : constant Natural := Header_Bytes (S_Off, S_Len);
      Addr  : Unsigned_64;
   begin
      Info :=
        (Client => 0, Raw_Elmt_Size => 0, Max_Nelmts_Bits => 0,
         Idx_Blk_Elmts => 0, Data_Blk_Min_Elmts => 0,
         Sup_Blk_Min_Data_Ptrs => 0, Max_Dblk_Page_Nelmts_Bits => 0,
         Idx_Blk_Addr => 0);
      Error := Bad_Signature;

      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('E'), Character'Pos ('A'),
         Character'Pos ('H'), Character'Pos ('D')]
      then
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 5) > 1 then
         return;
      end if;
      Info.Client := Buf (Pos + 5);
      Info.Raw_Elmt_Size := Natural (Buf (Pos + 6));
      Info.Max_Nelmts_Bits := Natural (Buf (Pos + 7));
      Info.Idx_Blk_Elmts := Natural (Buf (Pos + 8));
      Info.Data_Blk_Min_Elmts := Natural (Buf (Pos + 9));
      Info.Sup_Blk_Min_Data_Ptrs := Natural (Buf (Pos + 10));
      Info.Max_Dblk_Page_Nelmts_Bits := Natural (Buf (Pos + 11));

      Addr := Get_LE_Var
        (Buf, Buffer_Index (Pos + 12 + 6 * S_Len), S_Off);
      Info.Idx_Blk_Addr := Addr;

      if Info.Raw_Elmt_Size not in 1 .. 32 then
         return;
      end if;
      if Info.Max_Nelmts_Bits not in 1 .. Max_Nelmts_Bits then
         return;
      end if;
      if Info.Idx_Blk_Elmts not in 1 .. 255 then
         return;
      end if;
      if not Is_Pow2 (Unsigned_64 (Info.Data_Blk_Min_Elmts)) then
         return;
      end if;
      if not Is_Pow2 (Unsigned_64 (Info.Sup_Blk_Min_Data_Ptrs)) then
         return;
      end if;
      if Info.Max_Dblk_Page_Nelmts_Bits > Max_Page_Bits then
         Error := Unsupported;
         return;
      end if;
      if Addr = 0 then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Total) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Parse_Header;

   procedure Parse_Index_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Error    : out Error_Kind)
   is
      Addr : Unsigned_64;
   begin
      Error := Bad_Signature;
      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('E'), Character'Pos ('A'),
         Character'Pos ('I'), Character'Pos ('B')]
      then
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 5) /= Client then
         return;
      end if;
      Addr := Get_LE_Var (Buf, Buffer_Index (Pos + 6), S_Off);
      if Addr /= Unsigned_64 (Hdr_Addr) then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Size) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Parse_Index_Block;

   procedure Parse_Super_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Error    : out Error_Kind)
   is
      Addr : Unsigned_64;
   begin
      Error := Bad_Signature;
      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('E'), Character'Pos ('A'),
         Character'Pos ('S'), Character'Pos ('B')]
      then
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 5) /= Client then
         return;
      end if;
      Addr := Get_LE_Var (Buf, Buffer_Index (Pos + 6), S_Off);
      if Addr /= Unsigned_64 (Hdr_Addr) then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Size) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Parse_Super_Block;

   procedure Parse_Data_Block
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Client   : Unsigned_8;
      Hdr_Addr : File_Offset;
      Size     : Natural;
      Paged    : Boolean;
      BO_Width : Natural;
      Block_Offset : out Unsigned_64;
      Error    : out Error_Kind)
   is
      Addr : Unsigned_64;
      pragma Unreferenced (Paged);
   begin
      Block_Offset := 0;
      Error := Bad_Signature;
      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('E'), Character'Pos ('A'),
         Character'Pos ('D'), Character'Pos ('B')]
      then
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 5) /= Client then
         return;
      end if;
      Addr := Get_LE_Var (Buf, Buffer_Index (Pos + 6), S_Off);
      if Addr /= Unsigned_64 (Hdr_Addr) then
         return;
      end if;
      Block_Offset := Get_LE_Var
        (Buf, Buffer_Index (Pos + 6 + S_Off), BO_Width);
      if not Object_Header.Checksum_OK (Buf, Pos, Size) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Parse_Data_Block;

   procedure Parse_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Raw_Size : Natural;
      Filtered : Boolean;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   is
      A  : constant Unsigned_64 := Get_LE_Var (Buf, Pos, S_Off);
      SW : Natural;
      Undefined : Unsigned_64 := Unsigned_64'Last;
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if S_Off = 2 then
         Undefined := 16#FFFF#;
      elsif S_Off = 4 then
         Undefined := 16#FFFF_FFFF#;
      end if;
      if A = Undefined then
         Error := None;
         return;
      end if;
      if Filtered then
         if Raw_Size <= S_Off + 4 then
            return;
         end if;
         SW := Raw_Size - S_Off - 4;
         if SW not in 1 .. 8 then
            return;
         end if;
         Raw.Stored_Size :=
           Get_LE_Var (Buf, Buffer_Index (Pos + S_Off), SW);
         Raw.Filter_Mask :=
           Get_U32_LE (Buf, Buffer_Index (Pos + S_Off + SW));
      end if;
      Raw.Addr := A;
      Raw.Defined := True;
      Error := None;
   end Parse_Entry;

end Hdf5_Spot.Extensible_Array;
