--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  stream_sum: XOR-fold a whole file in fixed-size chunks and print
--  size + checksum. The 500 TiB pattern: constant memory, any size.
--  Usage: stream_sum <path>

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Stream_File;

procedure Stream_Sum is
   H      : Hdf5_Spot.Stream_File.Handle;
   Error  : Error_Kind;
   Size   : File_Offset;
   Cur    : Read_Cursor;
   Seg_Err : Error_Kind;
   Seg_Offset : File_Offset;
   Len    : Natural;
   Buf    : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
   Check  : Unsigned_64 := 0;
   Count  : Unsigned_64 := 0;
begin
   if Argument_Count /= 1 then
      Put_Line (Standard_Error, "usage: stream_sum <path>");
      return;
   end if;
   Hdf5_Spot.Stream_File.Open_Read (Argument (1), H, Error);
   if Error /= None then
      Put_Line ("open failed: " & Error'Image);
      return;
   end if;
   Hdf5_Spot.Stream_File.File_Size (H, Size, Error);
   if Error /= None then
      Put_Line ("size failed: " & Error'Image);
      Hdf5_Spot.Stream_File.Close (H);
      return;
   end if;
   Cur := Start_Reads (0, Size);
   while not Is_Done (Cur) loop
      Next_Segment (Cur, Max_Read_Chunk, Seg_Offset, Len, Seg_Err);
      exit when Seg_Err /= None;
      Hdf5_Spot.Stream_File.Read_At
        (H, Seg_Offset, Buf (1 .. Buffer_Index (Len)), Error);
      exit when Error /= None;
      for I in 1 .. Len loop
         Check := Check xor
           Shift_Left (Unsigned_64 (Buf (Buffer_Index (I))),
             Natural (Count mod 8) * 8);
         Count := Count + 1;
      end loop;
   end loop;
   Hdf5_Spot.Stream_File.Close (H);
   if Seg_Err /= None or else Error /= None then
      Put_Line ("stream failed");
      return;
   end if;
   Put_Line ("bytes:" & Count'Image);
   Put_Line ("xor-fold:" & Check'Image);
end Stream_Sum;
