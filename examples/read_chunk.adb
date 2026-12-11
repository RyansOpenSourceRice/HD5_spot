--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  read_chunk: dump one absolute range as hex (streaming, one chunk).
--  Usage: read_chunk <path> <offset> <length>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Stream_File;

procedure Read_Chunk is
   H      : Hdf5_Spot.Stream_File.Handle;
   Error  : Error_Kind;
   Offset : File_Offset;
   Len    : Natural;
   Buf    : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
   Hex    : constant String := "0123456789ABCDEF";
begin
   if Argument_Count /= 3 then
      Put_Line (Standard_Error, "usage: read_chunk <path> <offset> <length>");
      return;
   end if;
   Offset := File_Offset'Value (Argument (2));
   Len := Natural'Value (Argument (3));
   if Len = 0 or else Len > Max_Read_Chunk then
      Put_Line ("length must be 1 .." & Max_Read_Chunk'Image);
      return;
   end if;
   Hdf5_Spot.Stream_File.Open_Read (Argument (1), H, Error);
   if Error /= None then
      Put_Line ("open failed: " & Error'Image);
      return;
   end if;
   Hdf5_Spot.Stream_File.Read_At (H, Offset, Buf (1 .. Buffer_Index (Len)),
     Error);
   Hdf5_Spot.Stream_File.Close (H);
   if Error /= None then
      Put_Line ("read failed: " & Error'Image);
      return;
   end if;
   for I in 1 .. Len loop
      declare
         B : constant Unsigned_8 := Buf (Buffer_Index (I));
      begin
         Put (Hex (Natural (Shift_Right (B, 4)) + 1));
         Put (Hex (Natural (B and 16#0F#) + 1));
         if I mod 16 = 0 then
            New_Line;
         else
            Put (" ");
         end if;
      end;
   end loop;
   New_Line;
exception
   when Constraint_Error | Data_Error =>
      Put_Line (Standard_Error, "bad offset/length argument");
end Read_Chunk;
