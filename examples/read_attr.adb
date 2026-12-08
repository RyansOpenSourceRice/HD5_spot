--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  read_attr: stream one attribute's raw value bytes to stdout.
--  Usage: read_attr <file> <object-path> <attr-name> > out.bin
--  Only scalar little-endian integer/float attributes (v0.4.0).

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Text_IO.Text_Streams;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Attributes;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Groups;

procedure Read_Attr is
   H     : Hd5_Spot.Stream_File.Handle;
   Error : Error_Kind;
   Head  : Byte_Buffer (1 .. 512) := [others => 0];
   Super : Superblock_View;
   Addr  : File_Offset;
   Value : Byte_Buffer (1 .. Buffer_Index (Hd5_Spot.Attributes.Max_Attr_Data));
   Len   : Natural;
   Out_S : Ada.Text_IO.Text_Streams.Stream_Access;
begin
   if Argument_Count /= 3 then
      Put_Line (Standard_Error,
        "usage: read_attr <file> <object-path> <attr-name>");
      Set_Exit_Status (Failure);
      return;
   end if;
   Hd5_Spot.Stream_File.Open_Read (Argument (1), H, Error);
   if Error /= None then
      Put_Line (Standard_Error, "open failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Hd5_Spot.Stream_File.Read_At (H, 0, Head, Error);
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
   Hd5_Spot.Groups.Resolve_Path
     (H, Super.Root_Header_Address,
      Super.Size_Of_Offsets, Super.Size_Of_Lengths,
      Argument (2), Addr, Error);
   if Error /= None then
      Put_Line (Standard_Error, "resolve failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Hd5_Spot.Groups.Read_Attribute
     (H, Addr, Super.Size_Of_Offsets, Super.Size_Of_Lengths,
      Argument (3), Value, Len, Error);
   Hd5_Spot.Stream_File.Close (H);
   if Error /= None then
      Put_Line (Standard_Error, "attribute: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Out_S := Ada.Text_IO.Text_Streams.Stream (Standard_Output);
   for I in 1 .. Len loop
      Unsigned_8'Write (Out_S, Value (Buffer_Index (I)));
   end loop;
end Read_Attr;
