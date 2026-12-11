--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  write_filtered: create a canonical filtered-chunked file
--  (H5Pset_chunk + H5Pset_shuffle/H5Pset_deflate + H5Dwrite norm,
--  single-shot): root "dset_i32" (4x6 i32, contiguous 1..24),
--  "grp/shuf" (8x8 i32, 4x4 chunks, shuffle only), "grp/defl"
--  (8x8 i32, 4x4 chunks, deflate level 4), "grp/sd1" (12 i32,
--  3-element chunks, shuffle+deflate), and "grp/noisy" (8x8 i32,
--  4x4 chunks, deflate; a deterministic LCG value whose stored size
--  exceeds the logical chunk, exercising the stored-size bound).
--  Usage: write_filtered <file>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with System;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Groups;
with Hdf5_Spot.Writer;

procedure Write_Filtered is
   Error  : Error_Kind;
   Groups : Hdf5_Spot.Groups.Group_Name_Array;
   Data   : Hdf5_Spot.Groups.Dataset_Spec_Array;
   Attrs  : Hdf5_Spot.Groups.Attr_Spec_Array :=
     [others =>
        (Target_Len => 0, Target => [others => ' '],
         Name_Len => 0, Name => [others => ' '],
         D_Class => 0, D_Flags => 0, D_Size => 0,
         Data => [others => 0])];
   D1 : Byte_Buffer (1 .. 96) := [others => 0];
   D2 : Byte_Buffer (1 .. 256) := [others => 0];
   D3 : Byte_Buffer (1 .. 256) := [others => 0];
   D4 : Byte_Buffer (1 .. 48) := [others => 0];
   D5 : Byte_Buffer (1 .. 256) := [others => 0];

   procedure Put_I32
     (B : in out Byte_Buffer; First : Natural; Value : Unsigned_64)
   is
   begin
      for K in 0 .. 3 loop
         B (Buffer_Index (First + K)) :=
           Unsigned_8 ((Shift_Right (Value, 8 * K)) and 16#FF#);
      end loop;
   end Put_I32;

begin
   if Argument_Count /= 1 then
      Put_Line (Standard_Error, "usage: write_filtered <file>");
      Set_Exit_Status (Failure);
      return;
   end if;
   for G in Groups'Range loop
      Groups (G) := (Len => 0, Text => [others => ' ']);
   end loop;
   Groups (1) := (Len => 3, Text => ['g', 'r', 'p', others => ' ']);

   for I in 1 .. 24 loop
      Put_I32 (D1, (I - 1) * 4 + 1, Unsigned_64 (I));
   end loop;
   for I in 1 .. 64 loop
      Put_I32 (D2, (I - 1) * 4 + 1, Unsigned_64 (I));
   end loop;
   for I in 1 .. 64 loop
      Put_I32 (D3, (I - 1) * 4 + 1, Unsigned_64 (I));
   end loop;
   for I in 1 .. 12 loop
      Put_I32 (D4, (I - 1) * 4 + 1, Unsigned_64 (99 + I));
   end loop;
   --  Deterministic 32-bit LCG: incompressible enough that the
   --  stored chunk is larger than the logical one.
   declare
      X : Unsigned_32 := 1;
   begin
      for I in 1 .. 64 loop
         X := X * 1664525 + 1013904223;
         Put_I32 (D5, (I - 1) * 4 + 1, Unsigned_64 (X));
      end loop;
   end;

   for D in Data'Range loop
      Data (D) :=
        (Path_Len => 0, Path => [others => ' '], Rank => 0,
         Dims => [others => 0], D_Class => 0, D_Flags => 0,
         D_Size => 0, Data_Addr => System.Null_Address, Data_Len => 0,
         Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   end loop;
   Data (1) :=
     (Path_Len => 8, Path => ['d', 's', 'e', 't', '_', 'i', '3',
       '2', others => ' '],
      Rank => 2, Dims => [4, 6, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D1'Address, Data_Len => 96,
      Chunk_Rank => 0, Chunk_Dims => [others => 0],
      Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
      Chunk_Level => 0);
   Data (2) :=
     (Path_Len => 8, Path => ['g', 'r', 'p', '/', 's', 'h', 'u', 'f',
       others => ' '],
      Rank => 2, Dims => [8, 8, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D2'Address, Data_Len => 256,
      Chunk_Rank => 2, Chunk_Dims => [4, 4, others => 0],
      Chunk_Filter => Hdf5_Spot.Writer.Filter_Shuffle,
      Chunk_Level => 0);
   Data (3) :=
     (Path_Len => 8, Path => ['g', 'r', 'p', '/', 'd', 'e', 'f', 'l',
       others => ' '],
      Rank => 2, Dims => [8, 8, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D3'Address, Data_Len => 256,
      Chunk_Rank => 2, Chunk_Dims => [4, 4, others => 0],
      Chunk_Filter => Hdf5_Spot.Writer.Filter_Deflate,
      Chunk_Level => 4);
   Data (4) :=
     (Path_Len => 7, Path => ['g', 'r', 'p', '/', 's', 'd', '1',
       others => ' '],
      Rank => 1, Dims => [12, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D4'Address, Data_Len => 48,
      Chunk_Rank => 1, Chunk_Dims => [3, others => 0],
      Chunk_Filter => Hdf5_Spot.Writer.Filter_Shuffle_Deflate,
      Chunk_Level => 4);
   Data (5) :=
     (Path_Len => 9, Path => ['g', 'r', 'p', '/', 'n', 'o', 'i', 's',
       'y', others => ' '],
      Rank => 2, Dims => [8, 8, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D5'Address, Data_Len => 256,
      Chunk_Rank => 2, Chunk_Dims => [4, 4, others => 0],
      Chunk_Filter => Hdf5_Spot.Writer.Filter_Deflate,
      Chunk_Level => 4);

   Hdf5_Spot.Groups.Create_Multi_File
     (Argument (1), 1, Groups, 5, Data, 0, Attrs, Error);
   if Error /= None then
      Put_Line (Standard_Error, "write_filtered failed: " & Error'Image);
      Set_Exit_Status (Failure);
   end if;
exception
   when others =>
      Put_Line (Standard_Error, "write_filtered failed: bad argument");
      Set_Exit_Status (Failure);
end Write_Filtered;
