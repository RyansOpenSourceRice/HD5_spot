--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  write_multi: create a canonical multi-dataset file with nested
--  groups (HDF5 H5Fcreate/H5Gcreate/H5Dcreate norm, single-shot):
--  root "dset_i32" (4x6 i32 1..24), "grp/gdata" (4x6 i32 25..48),
--  "grp/sub/fdata" (8 f64 0.5..4.0). Usage: write_multi <file>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with System;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Groups;
with Hdf5_Spot.Writer;

procedure Write_Multi is
   Error : Error_Kind;
   Groups : Hdf5_Spot.Groups.Group_Name_Array;
   Data  : Hdf5_Spot.Groups.Dataset_Spec_Array;
   Attrs : Hdf5_Spot.Groups.Attr_Spec_Array :=
     [others =>
        (Target_Len => 0, Target => [others => ' '],
         Name_Len => 0, Name => [others => ' '],
         D_Class => 0, D_Flags => 0, D_Size => 0,
         Data => [others => 0])];
   D1 : Byte_Buffer (1 .. 96) := [others => 0];
   D2 : Byte_Buffer (1 .. 96) := [others => 0];
   D3 : Byte_Buffer (1 .. 64) := [others => 0];
   V : Unsigned_64;
begin
   if Argument_Count /= 1 then
      Put_Line (Standard_Error, "usage: write_multi <file>");
      Set_Exit_Status (Failure);
      return;
   end if;
   for G in Groups'Range loop
      Groups (G) := (Len => 0, Text => [others => ' ']);
   end loop;
   Groups (1) := (Len => 3, Text => ['g', 'r', 'p', others => ' ']);
   Groups (2) := (Len => 7,
     Text => ['g', 'r', 'p', '/', 's', 'u', 'b', others => ' ']);
   for I in 1 .. 24 loop
      V := Unsigned_64 (I);
      for B in 0 .. 3 loop
         D1 (Buffer_Index ((I - 1) * 4 + B + 1)) :=
           Unsigned_8 ((Shift_Right (V, 8 * B)) and 16#FF#);
      end loop;
      V := Unsigned_64 (I + 24);
      for B in 0 .. 3 loop
         D2 (Buffer_Index ((I - 1) * 4 + B + 1)) :=
           Unsigned_8 ((Shift_Right (V, 8 * B)) and 16#FF#);
      end loop;
   end loop;
   --  f64 values 0.5..4.0 as exact IEEE754 bit patterns.
   for I in 1 .. 8 loop
      declare
         Bits : Unsigned_64;
      begin
         if I = 1 then
            Bits := 16#3FE0_0000_0000_0000#;
         elsif I = 2 then
            Bits := 16#3FF0_0000_0000_0000#;
         elsif I = 3 then
            Bits := 16#3FF8_0000_0000_0000#;
         elsif I = 4 then
            Bits := 16#4000_0000_0000_0000#;
         elsif I = 5 then
            Bits := 16#4004_0000_0000_0000#;
         elsif I = 6 then
            Bits := 16#4008_0000_0000_0000#;
         elsif I = 7 then
            Bits := 16#400C_0000_0000_0000#;
         else
            Bits := 16#4010_0000_0000_0000#;
         end if;
         for B in 0 .. 7 loop
            D3 (Buffer_Index ((I - 1) * 8 + B + 1)) :=
              Unsigned_8 ((Shift_Right (Bits, 8 * B)) and 16#FF#);
         end loop;
      end;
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
     (Path_Len => 8, Path => ['d', 's', 'e', 't', '_', 'i', '3', '2',
       others => ' '],
      Rank => 2, Dims => [4, 6, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D1'Address, Data_Len => 96,
       Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   Data (2) :=
     (Path_Len => 9, Path => ['g', 'r', 'p', '/', 'g', 'd', 'a', 't',
       'a', others => ' '],
      Rank => 2, Dims => [4, 6, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => D2'Address, Data_Len => 96,
       Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   Data (3) :=
     (Path_Len => 13,
      Path => ['g', 'r', 'p', '/', 's', 'u', 'b', '/', 'f', 'd', 'a',
        't', 'a', others => ' '],
      Rank => 1, Dims => [8, others => 0],
      D_Class => Class_Floating, D_Flags => 16#20#, D_Size => 8,
      Data_Addr => D3'Address, Data_Len => 64,
       Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   Hdf5_Spot.Groups.Create_Multi_File
     (Argument (1), 2, Groups, 3, Data, 0, Attrs, Error);
   if Error /= None then
      Put_Line (Standard_Error, "write_multi failed: " & Error'Image);
      Set_Exit_Status (Failure);
   end if;
exception
   when others =>
      Put_Line (Standard_Error, "write_multi failed: bad argument");
      Set_Exit_Status (Failure);
end Write_Multi;
