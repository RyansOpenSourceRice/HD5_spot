--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  read_dataset: stream a dataset's raw elements to stdout.
--  Usage: read_dataset <file> </dataset-path> > out.bin
--  Contiguous and single-chunk little-endian integer/float datasets.

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Text_IO.Text_Streams;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Groups;

procedure Read_Dataset is
   H     : Hd5_Spot.Stream_File.Handle;
   Error : Error_Kind;
   Head  : Byte_Buffer (1 .. 512) := [others => 0];
   Super : Superblock_View;
   Addr  : File_Offset;
   Hdr   : Byte_Buffer (1 .. 4096);
   Hdr_Total : Natural;
   View  : Dataset_View;
   Cur   : Read_Cursor;
   Seg_Offset : File_Offset;
   Len   : Natural;
   Seg_Err : Error_Kind;
   Chunk : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
   Out_S : Ada.Text_IO.Text_Streams.Stream_Access;
begin
   if Argument_Count /= 2 then
      Put_Line (Standard_Error, "usage: read_dataset <file> </dataset>");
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
   --  Headers may span continuation blocks (modern writers put
   --  messages there); the Groups reader assembles one image.
   Hd5_Spot.Groups.Read_Header
     (H, Addr, Super.Size_Of_Offsets, Super.Size_Of_Lengths,
      Hdr, Hdr_Total, Error);
   if Error /= None then
      Put_Line (Standard_Error, "header read failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Locate (Hdr (Hdr'First .. Hdr_Total), Hdr'First, Super.Size_Of_Offsets,
     Super.Size_Of_Lengths, View, Error);
   if Error /= None then
      Put_Line (Standard_Error, "dataset: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   if View.Is_Chunked then
      declare
         Chunk_Addr : File_Offset;
      begin
         Hd5_Spot.Groups.Resolve_Single_Chunk
           (H, View, Super.Size_Of_Offsets, Chunk_Addr, Error);
         if Error /= None then
            Put_Line (Standard_Error, "dataset: " & Error'Image);
            Hd5_Spot.Stream_File.Close (H);
            Set_Exit_Status (Failure);
            return;
         end if;
         View.Data_Offset := Chunk_Addr;
      end;
   end if;
   Out_S := Ada.Text_IO.Text_Streams.Stream (Standard_Output);
   Cur := Start_Reads (View.Data_Offset, View.Data_Size);
   while not Is_Done (Cur) loop
      Next_Segment (Cur, Max_Read_Chunk, Seg_Offset, Len, Seg_Err);
      exit when Seg_Err /= None;
      Hd5_Spot.Stream_File.Read_At
        (H, Seg_Offset, Chunk (1 .. Buffer_Index (Len)), Error);
      exit when Error /= None;
      for I in 1 .. Len loop
         Unsigned_8'Write (Out_S, Chunk (Buffer_Index (I)));
      end loop;
   end loop;
   Hd5_Spot.Stream_File.Close (H);
   if Seg_Err /= None or else Error /= None then
      Put_Line (Standard_Error, "stream failed");
      Set_Exit_Status (Failure);
   end if;
end Read_Dataset;
