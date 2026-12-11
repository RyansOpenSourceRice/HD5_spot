--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  list_attrs: print the attribute names of one object (one per line).
--  Usage: list_attrs <file> <object-path>
--  Path "/" is the root group.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Attributes; use Hdf5_Spot.Attributes;
with Hdf5_Spot.Superblock; use Hdf5_Spot.Superblock;
with Hdf5_Spot.Stream_File;
with Hdf5_Spot.Groups; use Hdf5_Spot.Groups;

procedure List_Attrs is
   H     : Hdf5_Spot.Stream_File.Handle;
   Error : Error_Kind;
   Head  : Byte_Buffer (1 .. 512) := [others => 0];
   Super : Superblock_View;
   Addr  : File_Offset;
   Attrs : Attr_Name_Array;
   Count : Natural;
begin
   if Argument_Count /= 2 then
      Put_Line (Standard_Error, "usage: list_attrs <file> <object-path>");
      Set_Exit_Status (Failure);
      return;
   end if;
   Hdf5_Spot.Stream_File.Open_Read (Argument (1), H, Error);
   if Error /= None then
      Put_Line (Standard_Error, "open failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Hdf5_Spot.Stream_File.Read_At (H, 0, Head, Error);
   if Error /= None then
      Put_Line (Standard_Error, "read failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Parse (Head, Head'First, Super, Error);
   if Error /= None then
      Put_Line (Standard_Error, "superblock: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Resolve_Path
     (H, Super.Root_Header_Address,
      Super.Size_Of_Offsets, Super.Size_Of_Lengths,
      Argument (2), Addr, Error);
   if Error /= None then
      Put_Line (Standard_Error, "resolve failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   List_Attributes (H, Addr,
     Super.Size_Of_Offsets, Super.Size_Of_Lengths,
     Attrs, Count, Error);
   Hdf5_Spot.Stream_File.Close (H);
   if Error /= None then
      Put_Line (Standard_Error, "list failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   for I in 1 .. Count loop
      declare
         S : String (1 .. Attrs (I).Len);
      begin
         for C in 1 .. Attrs (I).Len loop
            S (C) := Character'Val (Attrs (I).Text (Buffer_Index (C)));
         end loop;
         Put_Line (S);
      end;
   end loop;
end List_Attrs;
