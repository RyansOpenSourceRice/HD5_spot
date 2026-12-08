--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  read_dataset: stream a dataset's raw elements to stdout.
--  Usage: read_dataset <file> </dataset-path> > out.bin
--  Only contiguous little-endian integer/float datasets (Phase 1).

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
   Hd5_Spot.Stream_File.Read_At (H, Addr, Hdr (1 .. 16), Error);
   if Error /= None then
      Put_Line (Standard_Error, "header read failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   if Hdr (1) /= 1 then
      Put_Line (Standard_Error, "header read failed: BAD_VERSION");
      Set_Exit_Status (Failure);
      return;
   end if;
   Hdr_Total := 16 + Natural (Get_U32_LE (Hdr, 9));
   if Hdr_Total > Hdr'Length then
      Put_Line (Standard_Error, "header read failed: UNSUPPORTED");
      Set_Exit_Status (Failure);
      return;
   end if;
   Hd5_Spot.Stream_File.Read_At
     (H, Addr, Hdr (1 .. Hdr_Total), Error);
   if Error /= None then
      Put_Line (Standard_Error, "header read failed: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
   end if;
   Locate (Hdr (1 .. Hdr_Total), Hdr'First, Super.Size_Of_Offsets,
     Super.Size_Of_Lengths, View, Error);
   if Error /= None then
      Put_Line (Standard_Error, "dataset: " & Error'Image);
      Set_Exit_Status (Failure);
      return;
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
