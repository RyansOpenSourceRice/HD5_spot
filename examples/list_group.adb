--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  list_group: print the link names of a group (one per line).
--  Usage: list_group <file> <group-path>
--  Path "/" is the root group.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Superblock; use Hdf5_Spot.Superblock;
with Hdf5_Spot.Stream_File;
with Hdf5_Spot.Symbol; use Hdf5_Spot.Symbol;
with Hdf5_Spot.Groups; use Hdf5_Spot.Groups;

procedure List_Group is
   H     : Hdf5_Spot.Stream_File.Handle;
   Error : Error_Kind;
   Head  : Byte_Buffer (1 .. 512) := [others => 0];
   Super : Superblock_View;
   Addr  : File_Offset;
   Links : Link_Array;
   Count : Natural;
   C     : Link_Cursor;
   Kind  : Link_Kind;
   Total : Unsigned_64;
   Nm    : String (1 .. Max_Name_Len);
   NL    : Natural;
   Tgt   : File_Offset;
begin
   if Argument_Count /= 2 then
      Put_Line (Standard_Error, "usage: list_group <file> <group-path>");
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
   Hdf5_Spot.Groups.Open_Links
     (H, Addr, Super.Size_Of_Offsets, Super.Size_Of_Lengths,
      C, Kind, Total, Error);
   if Error = None and then Kind = Link_Compact then
      Hdf5_Spot.Groups.List_Group
        (H, Addr, Super.Size_Of_Offsets, Super.Size_Of_Lengths,
         Links, Count, Error);
      if Error = None then
         for I in 1 .. Count loop
            Put_Line (Links (I).Name (1 .. Links (I).Len));
         end loop;
      end if;
   elsif Error = None then
      loop
         Hdf5_Spot.Groups.Next_Link (H, C, Nm, NL, Tgt, Error);
         exit when Error = Not_Found;
         if Error /= None then
            exit;
         end if;
         Put_Line (Nm (1 .. NL));
      end loop;
      if Error = Not_Found then
         Error := None;
      end if;
   end if;
   Hdf5_Spot.Stream_File.Close (H);
   if Error /= None then
      Put_Line (Standard_Error, "list failed: " & Error'Image);
      Set_Exit_Status (Failure);
   end if;
end List_Group;
