--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  write_attrs: create a multi-dataset nested-group file with scalar
--  attributes created with the file (H5Acreate/H5Awrite equivalent,
--  creation-time only). Tree:
--    root       attr "version"  int32 = 7
--    "grp"      attr "level"    int16 = 3
--    "grp/dset" attr "scale"    float64 = 1.5
--  Value: "grp/dset" (4 x i32, 10..13). Usage: write_attrs <file>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with System;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Groups;
with Hdf5_Spot.Writer;

procedure Write_Attrs is
   Error : Error_Kind;
   Groups : Hdf5_Spot.Groups.Group_Name_Array;
   Data : Hdf5_Spot.Groups.Dataset_Spec_Array;
   Attrs : Hdf5_Spot.Groups.Attr_Spec_Array;
   Values : Byte_Buffer (1 .. 16) := [others => 0];
begin
   if Argument_Count /= 1 then
      Put_Line (Standard_Error, "usage: write_attrs <file>");
      Set_Exit_Status (Failure);
      return;
   end if;

   for G in Groups'Range loop
      Groups (G) := (Len => 0, Text => [others => ' ']);
   end loop;
   Groups (1) := (Len => 3, Text => ['g', 'r', 'p', others => ' ']);

   for D in Data'Range loop
      Data (D) :=
        (Path_Len => 0, Path => [others => ' '], Rank => 0,
         Dims => [others => 0], D_Class => 0, D_Flags => 0,
         D_Size => 0, Data_Addr => System.Null_Address, Data_Len => 0,
         Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);
   end loop;
   for I in 1 .. 4 loop
      Values (Buffer_Index ((I - 1) * 4 + 1)) :=
        Unsigned_8 (9 + I);
   end loop;
   Data (1) :=
     (Path_Len => 8,
      Path => ['g', 'r', 'p', '/', 'd', 's', 'e', 't', others => ' '],
      Rank => 1, Dims => [4, others => 0],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data_Addr => Values'Address, Data_Len => 16,
       Chunk_Rank => 0, Chunk_Dims => [others => 0],
         Chunk_Filter => Hdf5_Spot.Writer.Filter_None,
         Chunk_Level => 0);

   --  Root attribute: int32 7.
   Attrs (1) :=
     (Target_Len => 0, Target => [others => ' '],
      Name_Len => 7, Name => ['v', 'e', 'r', 's', 'i', 'o', 'n', others => ' '],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 4,
      Data => [7, 0, 0, 0, others => 0]);
   --  Group attribute: int16 3.
   Attrs (2) :=
     (Target_Len => 3, Target => ['g', 'r', 'p', others => ' '],
      Name_Len => 5, Name => ['l', 'e', 'v', 'e', 'l', others => ' '],
      D_Class => Class_Fixed_Point, D_Flags => 16#08#, D_Size => 2,
      Data => [3, 0, others => 0]);
   --  Dataset attribute: float64 1.5 (0x3FF8000000000000 LE).
   Attrs (3) :=
     (Target_Len => 8,
      Target => ['g', 'r', 'p', '/', 'd', 's', 'e', 't', others => ' '],
      Name_Len => 5, Name => ['s', 'c', 'a', 'l', 'e', others => ' '],
      D_Class => Class_Floating, D_Flags => 16#20#, D_Size => 8,
      Data => [0, 0, 0, 0, 0, 0, 248, 63, others => 0]);
   for A in 4 .. Attrs'Last loop
      Attrs (A) :=
        (Target_Len => 0, Target => [others => ' '],
         Name_Len => 0, Name => [others => ' '],
         D_Class => 0, D_Flags => 0, D_Size => 0,
         Data => [others => 0]);
   end loop;

   Hdf5_Spot.Groups.Create_Multi_File
     (Argument (1), 1, Groups, 1, Data, 3, Attrs, Error);
   if Error /= None then
      Put_Line (Standard_Error, "write_attrs failed: " & Error'Image);
      Set_Exit_Status (Failure);
   end if;
exception
   when others =>
      Put_Line (Standard_Error, "write_attrs failed: bad argument");
      Set_Exit_Status (Failure);
end Write_Attrs;
