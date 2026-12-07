--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  open_info: print the superblock of a file (or the refusal reason).
--  Usage: open_info <path>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;
with Hd5_Spot.Stream_File;

procedure Open_Info is
   H     : Hd5_Spot.Stream_File.Handle;
   Error : Error_Kind;
   Head  : Byte_Buffer (1 .. 512) := [others => 0];
   View  : Superblock_View;
begin
   if Argument_Count /= 1 then
      Put_Line (Standard_Error, "usage: open_info <path>");
      return;
   end if;
   Hd5_Spot.Stream_File.Open_Read (Argument (1), H, Error);
   if Error /= None then
      Put_Line ("open failed: " & Error'Image);
      return;
   end if;
   Hd5_Spot.Stream_File.Read_At (H, 0, Head, Error);
   if Error /= None then
      Put_Line ("read failed: " & Error'Image);
      Hd5_Spot.Stream_File.Close (H);
      return;
   end if;
   Parse (Head, Head'First, View, Error);
   Hd5_Spot.Stream_File.Close (H);
   if Error /= None then
      Put_Line ("not a supported HDF5 head: " & Error'Image);
      return;
   end if;
   Put_Line ("superblock version:" & View.Version'Image);
   Put_Line ("end of file: " & View.End_Of_File_Address'Image);
   Put_Line ("root header: " & View.Root_Header_Address'Image);
end Open_Info;
