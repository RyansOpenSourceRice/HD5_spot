--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

with Hd5_Spot.Object_Header;

package body Hd5_Spot.Fixed_Array is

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
         pragma Loop_Invariant (P <= Buf'Last);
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

   --  Layout version 4 stores a filtered chunk size in "one more byte
   --  than the unfiltered size needs, capped at 8"; version 5 uses
   --  Size of Offsets.
   function V4_Size_Width (V : Unsigned_64) return Natural is
     (if V <= 16#FF# then 2
      elsif V <= 16#FFFF# then 3
      elsif V <= 16#FF_FFFF# then 4
      elsif V <= 16#FFFF_FFFF# then 5
      elsif V <= 16#FF_FFFF_FFFF# then 6
      elsif V <= 16#FFFF_FFFF_FFFF# then 7
      else 8);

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
      if Raw = 0 or else Raw > Unsigned_64 (Dataset.Max_Chunks) then
         Error := Unsupported;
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
         Max_Entries => Natural (Raw),
         Data_Addr   => Addr);
      --  Entry size is bounded by the largest supported form
      --  (offset + offset + mask); zero or huge values are corrupt.
      if Info.Entry_Size not in 1 .. 32 then
         Error := Bad_Layout;
         return;
      end if;
      Error := None;
   end Parse_Header;

   procedure Parse_Block
     (Buf            : Byte_Buffer;
      Pos            : Buffer_Index;
      S_Off          : Natural;
      Layout_Version : Natural;
      Info           : Header_Info;
      View           : Dataset.Dataset_View;
      Plan           : out Dataset.Chunk_Plan;
      Error          : out Error_Kind)
   is
      Total    : constant Natural :=
        Block_Bytes (S_Off, Info.Max_Entries, Info.Entry_Size);
      Elem_At  : constant Buffer_Index :=
        Pos + 6 + Buffer_Index (S_Off);
      C_Bytes  : constant Unsigned_64 := View.Chunk_Bytes;
      Size_W   : constant Natural :=
        (if Layout_Version >= 5 then S_Off
         else V4_Size_Width (C_Bytes));
      Expect_ES : Natural;
      Undefined : constant Unsigned_64 := Undefined_Offset (S_Off);
      Addr      : Unsigned_64;
      Stored    : Unsigned_64;
      Mask      : Unsigned_32;
      Origin    : Dataset.Dim_Array := [others => 0];
      Idx       : Unsigned_64;
      Grid      : Unsigned_64;
   begin
      for I in Plan.Entries'Range loop
         Plan.Entries (I) :=
           (Origin => [others => 0], Addr => 0, Stored_Size => 0);
      end loop;
      Plan.Count := 0;
      Plan.Chunk_Bytes := 0;
      Error := Bad_Signature;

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
      if Info.Client /= (if View.Is_Filtered then 1 else 0) then
         return;
      end if;
      if not Object_Header.Checksum_OK (Buf, Pos, Total) then
         Error := Bad_Checksum;
         return;
      end if;
      --  The data block is paged when the array has more entries than
      --  fit in one page. Max_Entries <= 64 makes page bits >= 6
      --  always unpaged; smaller page sizes are refused.
      if Info.Page_Bits < 6
        and then Info.Max_Entries
          > Natural (Shift_Left (Unsigned_32 (1), Info.Page_Bits))
      then
         Error := Unsupported;
         return;
      end if;
      Expect_ES :=
        (if not View.Is_Filtered then S_Off
         else S_Off + Size_W + 4);
      if Info.Entry_Size /= Expect_ES or else Size_W not in 1 .. 8 then
         Error := Unsupported;
         return;
      end if;
      if Info.Max_Entries /= View.Chunk_Count then
         Error := Unsupported;
         return;
      end if;

      for I in 0 .. Info.Max_Entries - 1 loop
         pragma Loop_Invariant (Plan.Count = I);
         declare
            Ent_At : constant Buffer_Index :=
              Elem_At + Buffer_Index (I * Info.Entry_Size + 1) - 1;
         begin
            Addr := Get_LE_Var (Buf, Ent_At, S_Off);
            if Addr = Undefined then
               Error := Unsupported;
               return;
            end if;
            if View.Is_Filtered then
               Stored := Get_LE_Var
                 (Buf, Ent_At + Buffer_Index (S_Off), Size_W);
               Mask := Get_U32_LE
                 (Buf, Ent_At + Buffer_Index (S_Off + Size_W));
               if Mask /= 0 then
                  Error := Unsupported;
                  return;
               end if;
               if Stored = 0
                 or else Stored > Unsigned_64 (Max_Stored_Chunk)
               then
                  Error := Bad_Layout;
                  return;
               end if;
            else
               Stored := C_Bytes;
               if C_Bytes > Unsigned_64 (Unsigned_32'Last) then
                  Error := Unsupported;
                  return;
               end if;
            end if;
            if Stored > Unsigned_64'Last - Addr then
               Error := Bad_Offset;
               return;
            end if;
         end;

         --  Linear row-major chunk index -> element origin.
         Idx := Unsigned_64 (I);
         for K in 1 .. View.Rank loop
            declare
               D : constant Natural := View.Rank + 1 - K;
            begin
               if View.Chunk_Dims (D) = 0 then
                  Error := Unsupported;
                  return;
               end if;
               Grid := View.Dims (D) / View.Chunk_Dims (D);
               if Grid = 0 then
                  Error := Unsupported;
                  return;
               end if;
               Origin (D) := (Idx mod Grid) * View.Chunk_Dims (D);
               Idx := Idx / Grid;
            end;
         end loop;
         for D in View.Rank + 1 .. Dataset.Max_Dims loop
            Origin (D) := 0;
         end loop;

         --  No two chunk extents may overlap.
         for J in 1 .. Dataset.Max_Chunks loop
            exit when J > Plan.Count;
            declare
               A : constant Unsigned_64 := Plan.Entries (J).Addr;
               B : constant Unsigned_64 :=
                 Unsigned_64 (Plan.Entries (J).Stored_Size);
            begin
               if B = 0 then
                  Error := Bad_Layout;
                  return;
               end if;
               if not (Addr + Stored <= A or else A + B <= Addr) then
                  Error := Bad_Layout;
                  return;
               end if;
            end;
         end loop;

         Plan.Entries (Plan.Count + 1) :=
           (Origin      => Origin,
            Addr        => Addr,
            Stored_Size => Unsigned_32 (Stored));
         Plan.Count := Plan.Count + 1;
      end loop;

      Plan.Chunk_Bytes := C_Bytes;
      Error := None;
   end Parse_Block;

end Hd5_Spot.Fixed_Array;
