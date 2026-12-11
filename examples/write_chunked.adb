--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  write_chunked: create a canonical mixed file (H5Fcreate/H5Gcreate/
--  H5Dcreate/H5Dwrite norm, single-shot): root "dset_i32" (4x6 i32,
--  contiguous 1..24), "grp/cdata" (8x8 i32, 4x4 chunks, 1..64), and
--  "grp/r1" (12 i32, 3-element chunks, 100..111). Chunked datasets
--  use the multi-object API's chunking property. Usage:
--  write_chunked <file>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with System;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Groups;
with Hdf5_Spot.Writer;

procedure Write_Chunked is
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
   D3 : Byte_Buffer (1 .. 48) := [others => 0];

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
      Put_Line (Standard_Error, "usage: write_chunked <file>");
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
   for I in 1 .. 12 loop
      Put_I32 (D3, (I - 1) * 4 + 1, Unsigned_64 (99 + I));
   end loop;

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
     (Path_Len => 9, Path => ['g', 'r', 'p', '/', 'c', 'd', 'a', 't',
       'a', others => ' '],
      Rank => 2, Dims => [8, 8, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D2'Address, Data_Len => 256,
      Chunk_Rank => 2, Chunk_Dims => [4, 4, others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   Data (3) :=
     (Path_Len => 6, Path => ['g', 'r', 'p', '/', 'r', '1',
       others => ' '],
      Rank => 1, Dims => [12, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D3'Address, Data_Len => 48,
      Chunk_Rank => 1, Chunk_Dims => [3, others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);

   Hdf5_Spot.Groups.Create_Multi_File
     (Argument (1), 1, Groups, 3, Data, 0, Attrs, Error);
   if Error /= None then
      Put_Line (Standard_Error, "write_chunked failed: " & Error'Image);
      Set_Exit_Status (Failure);
   end if;
exception
   when others =>
      Put_Line (Standard_Error, "write_chunked failed: bad argument");
      Set_Exit_Status (Failure);
end Write_Chunked;
