--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

with Hdf5_Spot.Object_Header;

package body Hdf5_Spot.Fixed_Array is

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

   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
        when 2 => 16#FFFF#,
        when 4 => 16#FFFF_FFFF#,
        when others => Unsigned_64'Last)
   with Inline;

   function Prefix_Bytes
     (Info : Header_Info; S_Off : Natural) return Natural
   is
      NP : constant Unsigned_64 := Pages (Info);
      B  : Natural;
   begin
      if Info.Page_Bits > Max_Page_Bits or else NP > Unsigned_64 (Natural'Last)
      then
         return 0;
      end if;
      B := Bitmap_Bytes (NP);
      if B > Max_Page_Bytes
        or else 6 + S_Off + B + 4 > Max_Page_Bytes + 4
      then
         return 0;
      end if;
      return 6 + S_Off + B + 4;
   end Prefix_Bytes;

   function Block_Bytes
     (Info : Header_Info; S_Off : Natural) return Natural
   is
      E : Unsigned_64;
   begin
      if Info.Entry_Size not in 1 .. 32 then
         return 0;
      end if;
      if Info.Max_Entries > Unsigned_64 (Natural'Last) then
         return 0;
      end if;
      E := Unsigned_64 (Natural (Info.Max_Entries))
        * Unsigned_64 (Info.Entry_Size);
      if E + 4 > Unsigned_64 (Max_Page_Bytes + 4) then
         return 0;
      end if;
      return 10 + S_Off + Natural (E);
   end Block_Bytes;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header_Info;
      Error : out Error_Kind)
   is
      Total : constant Natural := Header_Bytes (S_Off, S_Len);
      Raw   : Unsigned_64;
      Addr  : Unsigned_64;
      PE    : Unsigned_64;
      EB    : Natural;
   begin
      Info :=
        (Client => 0, Entry_Size => 0, Page_Bits => 0,
         Max_Entries => 0, Data_Addr => 0);
      Error := Bad_Signature;

      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('F'), Character'Pos ('A'),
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
      Raw := Get_LE_Var (Buf, Pos + 8, S_Len);
      if Raw = 0 then
         return;
      end if;
      Addr := Get_LE_Var (Buf, Pos + 8 + Buffer_Index (S_Len), S_Off);
      if Addr = Undefined_Offset (S_Off) then
         Error := Unsupported;
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Total) then
         Error := Bad_Checksum;
         return;
      end if;
      Info :=
        (Client      => Buf (Pos + 5),
         Entry_Size  => Natural (Buf (Pos + 6)),
         Page_Bits   => Natural (Buf (Pos + 7)),
         Max_Entries => Raw,
         Data_Addr   => Addr);
      if Info.Entry_Size not in 1 .. 32 then
         Error := Bad_Layout;
         return;
      end if;
      if Info.Page_Bits > Max_Page_Bits then
         Error := Unsupported;
         return;
      end if;
      PE := Page_Entries (Info.Page_Bits);
      if PE = 0 then
         Error := Unsupported;
         return;
      end if;
      --  Bound the buffer needed to read one page, or the whole
      --  unpaged block, to Max_Page_Bytes (entries) + checksum.
      if Info.Max_Entries > PE then
         EB := Natural (PE);
      else
         if Info.Max_Entries > Unsigned_64 (Natural'Last) then
            Error := Unsupported;
            return;
         end if;
         EB := Natural (Info.Max_Entries);
      end if;
      if EB = 0
        or else Unsigned_64 (EB) * Unsigned_64 (Info.Entry_Size)
          > Unsigned_64 (Max_Page_Bytes)
      then
         Error := Unsupported;
         return;
      end if;
      Error := None;
   end Parse_Header;

   function Entries_In_Page
     (Info : Header_Info; Page : Unsigned_64) return Unsigned_64
   is
      PE : constant Unsigned_64 := Page_Entries (Info.Page_Bits);
   begin
      if PE = 0 or else Page >= Pages (Info) then
         return 0;
      elsif Page = Pages (Info) - 1 then
         return Info.Max_Entries - Page * PE;
      else
         return PE;
      end if;
   end Entries_In_Page;

   function Page_Bytes
     (Info : Header_Info; Page : Unsigned_64) return Natural
   is
      N : constant Unsigned_64 := Entries_In_Page (Info, Page);
   begin
      if Info.Entry_Size = 0 then
         return 0;
      end if;
      if N = 0
        or else N > Unsigned_64 (Max_Page_Bytes / Info.Entry_Size)
      then
         return 0;
      end if;
      return Natural (N) * Info.Entry_Size + 4;
   end Page_Bytes;

   procedure Parse_Paged_Prefix
     (Buf       : Byte_Buffer;
      Pos       : Buffer_Index;
      S_Off     : Natural;
      Info      : Header_Info;
      Hdr_Addr  : File_Offset;
      Error     : out Error_Kind)
   is
      Prefix : constant Natural := Prefix_Bytes (Info, S_Off);
      Addr   : Unsigned_64;
   begin
      Error := Bad_Signature;
      if Prefix = 0 or else Prefix > 65_536 then
         Error := Unsupported;
         return;
      end if;
      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('F'), Character'Pos ('A'),
         Character'Pos ('D'), Character'Pos ('B')]
      then
         return;
      end if;
      if Buf (Pos + 4) /= 0 then
         Error := Bad_Version;
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 5) /= Info.Client then
         return;
      end if;
      Addr := Get_LE_Var (Buf, Pos + 6, S_Off);
      if Addr /= Unsigned_64 (Hdr_Addr) then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Prefix) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
   end Parse_Paged_Prefix;

   function Page_Initialized
     (Buf        : Byte_Buffer;
      Prefix_Pos : Buffer_Index;
      S_Off      : Natural;
      Page       : Unsigned_64) return Boolean
   is
      Bitmap_At : Buffer_Index;
      Byte_At   : Natural;
      Mask      : Unsigned_8;
   begin
      if Page / 8 > Unsigned_64 (Natural'Last) then
         return False;
      end if;
      Byte_At := Natural (Page / 8);
      if Buf'Last < 6 + S_Off then
         return False;
      end if;
      if Prefix_Pos > Buf'Last - (6 + S_Off) then
         return False;
      end if;
      Bitmap_At := Buffer_Index (Prefix_Pos + 6 + S_Off);
      if Bitmap_At > Buf'Last then
         return False;
      end if;
      if Byte_At > Buf'Last - Bitmap_At then
         return False;
      end if;
      Mask := Shift_Right (Unsigned_8 (16#80#), Natural (Page mod 8));
      return (Buf (Bitmap_At + Byte_At) and Mask) /= 0;
   end Page_Initialized;

   procedure Check_Page
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Bytes : Natural;
      Error : out Error_Kind)
   is
   begin
      if Bytes > 65_536 then
         Error := Unsupported;
         return;
      end if;
      if Object_Header.Checksum_OK (Buf, Pos, Bytes) then
         Error := None;
      else
         Error := Bad_Checksum;
      end if;
   end Check_Page;

   procedure Parse_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Size_W   : Natural;
      Filtered : Boolean;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   is
      A : constant Unsigned_64 := Get_LE_Var (Buf, Pos, S_Off);
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if A = Undefined_Offset (S_Off) then
         Error := None;
         return;
      end if;
      Raw.Addr := A;
      Raw.Defined := True;
      if Filtered then
         Raw.Stored_Size :=
           Get_LE_Var (Buf, Pos + Buffer_Index (S_Off), Size_W);
         Raw.Filter_Mask :=
           Get_U32_LE (Buf, Pos + Buffer_Index (S_Off + Size_W));
      end if;
      Error := None;
   end Parse_Entry;

end Hdf5_Spot.Fixed_Array;
