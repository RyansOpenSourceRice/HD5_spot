--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  write_dataset: create a new file with one contiguous little-endian
--  integer dataset and stream the values in.
--  Usage: write_dataset <file> <name> <elem-size> <d1> [d2 ...]
--  Rank is the dimension count (1..8); values are the sequence
--  1..N as little-endian integers of the element size (1/2/4/8).
--  Only root-level names (no '/') in v0.5.0.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Groups;

procedure Write_Dataset is
   Error : Error_Kind;
   Rank  : Natural;
   Dims  : Dim_Array := [others => 0];
   Total : Unsigned_64 := 1;
   Size  : Natural;
   Data  : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
   Len   : Natural;
begin
   if Argument_Count < 4 then
      Put_Line (Standard_Error,
        "usage: write_dataset <file> <name> <elem-size> <d1> [d2 ...]");
      Set_Exit_Status (Failure);
      return;
   end if;
   Rank := Argument_Count - 3;
   if Rank not in 1 .. Max_Dims then
      Put_Line (Standard_Error, "rank 1..8");
      Set_Exit_Status (Failure);
      return;
   end if;
   Size := Natural'Value (Argument (3));
   if Size /= 1 and then Size /= 2 and then Size /= 4 and then Size /= 8 then
      Put_Line (Standard_Error, "elem-size 1/2/4/8");
      Set_Exit_Status (Failure);
      return;
   end if;
   for D in 1 .. Rank loop
      Dims (D) := Unsigned_64'Value (Argument (3 + D));
      if Dims (D) = 0
        or else Total > Unsigned_64'Last / Dims (D)
      then
         Put_Line (Standard_Error, "bad dimension");
         Set_Exit_Status (Failure);
         return;
      end if;
      Total := Total * Dims (D);
   end loop;
   if Total > Unsigned_64 (Max_Read_Chunk) / Unsigned_64 (Size) then
      Put_Line (Standard_Error, "value too large for v0.5.0");
      Set_Exit_Status (Failure);
      return;
   end if;
   Len := Natural (Total * Unsigned_64 (Size));
   for I in 1 .. Total loop
      for B in 0 .. Size - 1 loop
         Data (Buffer_Index ((I - 1) * Unsigned_64 (Size)
           + Unsigned_64 (B) + 1)) :=
           Unsigned_8 ((Shift_Right (I, 8 * B)) and 16#FF#);
      end loop;
   end loop;
   Hdf5_Spot.Groups.Create_Dataset_File
     (Argument (1), Argument (2), Rank, Dims,
      Class_Fixed_Point, 16#08#, Size,
      Data (1 .. Buffer_Index (Len)), Error);
   if Error /= None then
      Put_Line (Standard_Error, "write failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
exception
   when others =>
      Put_Line (Standard_Error, "write failed: bad argument");
      Set_Exit_Status (Failure);
end Write_Dataset;
