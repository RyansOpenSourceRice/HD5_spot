--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  read_dataset: stream a dataset's raw elements to stdout.
--  Usage: read_dataset <file> </dataset-path> > out.bin
--  Version-1 and version-2 object headers, contiguous and chunked
--  (v1 B-tree, Single Chunk, or unpaged Fixed Array) little-endian
--  integer/float datasets, unfiltered plus shuffle/deflate filtered
--  (1 MiB logical chunk cap).

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Text_IO.Text_Streams;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Groups;
with Hd5_Spot.Filters;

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
         Plan : Dataset.Chunk_Plan;
      begin
         Hd5_Spot.Groups.Resolve_Chunk_List
           (H, View, Super.Size_Of_Offsets, Super.Size_Of_Lengths, Plan, Error);
         if Error /= None then
            Put_Line (Standard_Error, "dataset: " & Error'Image);
            Hd5_Spot.Stream_File.Close (H);
            Set_Exit_Status (Failure);
            return;
         end if;
         if View.Is_Filtered then
            --  Filtered scatter: decompress each chunk (shuffle /
            --  deflate via C shim) then row-wise emit. Bounded
            --  memory (two 1 MiB buffers), streaming I/O, order
            --  defense identical to the unfiltered map.
            declare
               R      : constant Natural := View.Rank;
               E_Nat  : constant Natural := View.Datatype.Elem_Size;
               E_Size : constant Unsigned_64 := Unsigned_64 (E_Nat);
               G      : array (1 .. 8) of Natural := [others => 1];
               Stride : array (1 .. 8) of Natural := [others => 1];
               Outer  : Unsigned_64;
               Coord  : array (1 .. 8) of Unsigned_64 := [others => 0];
               Stored : Byte_Buffer (1 .. Buffer_Index (Max_Stored_Chunk));
               Decomp : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
               S_Err  : Error_Kind := None;
               C_Bytes : Natural;
            begin
               if Plan.Chunk_Bytes = 0
                 or else Plan.Chunk_Bytes > Unsigned_64 (Max_Read_Chunk)
               then
                  Put_Line (Standard_Error, "dataset: UNSUPPORTED");
                  Hd5_Spot.Stream_File.Close (H);
                  Set_Exit_Status (Failure);
                  return;
               end if;
               C_Bytes := Natural (Plan.Chunk_Bytes);
               for D in 1 .. 8 loop
                  exit when D > R;
                  G (D) := Natural (View.Dims (D) / View.Chunk_Dims (D));
               end loop;
               Stride (R) := 1;
               for D in reverse 1 .. 8 loop
                  if D < R then
                     Stride (D) := Stride (D + 1) * G (D + 1);
                  end if;
               end loop;
               Outer := View.Total_Elems / View.Dims (R);
               Out_S :=
                 Ada.Text_IO.Text_Streams.Stream (Standard_Output);
               for O in Unsigned_64 range 0 .. Outer - 1 loop
                  declare
                     Within_Lin : Unsigned_64 := 0;
                     Gout       : array (1 .. 8) of Natural :=
                       [others => 0];
                  begin
                     if R > 1 then
                        for D in 1 .. 8 loop
                           exit when D >= R;
                           Gout (D) :=
                             Natural (Coord (D) / View.Chunk_Dims (D));
                           Within_Lin :=
                             Within_Lin *
                               View.Chunk_Dims (D) +
                               (Coord (D) mod View.Chunk_Dims (D));
                        end loop;
                     end if;
                     for K in 1 .. 64 loop
                        exit when K > G (R);
                        declare
                           Idx : Natural := K;
                           S_Len : Natural;
                           Seg_Off : Natural;
                           Need : Natural;
                        begin
                           if R > 1 then
                              Idx := 1;
                              for D in 1 .. 8 loop
                                 exit when D >= R;
                                 Idx := Idx +
                                   Gout (D) * Stride (D);
                              end loop;
                              Idx := Idx + (K - 1);
                           end if;
                           for D in 1 .. 8 loop
                              exit when D > R;
                              declare
                                 Want : Unsigned_64;
                              begin
                                 if D < R then
                                    Want :=
                                      Unsigned_64 (Gout (D)) *
                                      View.Chunk_Dims (D);
                                 elsif D = R then
                                    Want :=
                                      Unsigned_64 (K - 1) *
                                      View.Chunk_Dims (D);
                                 else
                                    Want := 0;
                                 end if;
                                 if Plan.Entries (Idx).Origin (D) /=
                                   Want
                                 then
                                    Put_Line (Standard_Error,
                                      "dataset: UNSUPPORTED");
                                    Hd5_Spot.Stream_File.Close (H);
                                    Set_Exit_Status (Failure);
                                    return;
                                 end if;
                              end;
                           end loop;
                           if Plan.Entries (Idx).Stored_Size = 0
                             or else Plan.Entries (Idx).Stored_Size >
                               Unsigned_32 (Max_Stored_Chunk)
                           then
                              Put_Line (Standard_Error,
                                "dataset: UNSUPPORTED");
                              Hd5_Spot.Stream_File.Close (H);
                              Set_Exit_Status (Failure);
                              return;
                           end if;
                           S_Len :=
                             Natural (Plan.Entries (Idx).Stored_Size);
                           Hd5_Spot.Stream_File.Read_At
                             (H, Plan.Entries (Idx).Addr,
                              Stored (1 .. Buffer_Index (S_Len)),
                              S_Err);
                           exit when S_Err /= None;
                           Hd5_Spot.Filters.Decompress_Chunk
                             (Stored, S_Len, Decomp, C_Bytes,
                              View.Has_Shuffle, View.Has_Deflate,
                              E_Nat, S_Err);
                           exit when S_Err /= None;
                           Seg_Off :=
                             Natural (Within_Lin *
                               View.Chunk_Dims (R) * E_Size) + 1;
                           Need := Natural (View.Chunk_Dims (R) * E_Size);
                           for I in 0 .. Need - 1 loop
                              Unsigned_8'Write
                                (Out_S, Decomp (Buffer_Index (Seg_Off + I)));
                           end loop;
                        end;
                     end loop;
                     exit when S_Err /= None;
                     if S_Err /= None then
                        Put_Line (Standard_Error, "dataset: " & S_Err'Image);
                        Hd5_Spot.Stream_File.Close (H);
                        Set_Exit_Status (Failure);
                        return;
                     end if;
                     if R > 1 then
                        for D in reverse 1 .. 8 loop
                           if D < R then
                              if Coord (D) + 1 < View.Dims (D) then
                                 Coord (D) := Coord (D) + 1;
                                 exit;
                              else
                                 Coord (D) := 0;
                              end if;
                           end if;
                        end loop;
                     end if;
                  end;
               end loop;
               Hd5_Spot.Stream_File.Close (H);
               return;
            end;
         elsif Plan.Count = 1 then
            View.Data_Offset := Plan.Entries (1).Addr;
         else
            --  Multi-chunk scatter (generic rank, exact division).
            --  Row-wise: each logical last-dim line gathers G_Last
            --  segments from the chunk grid. Bounded memory (one
            --  segment), streaming I/O, never a misread (order and
            --  coverage validated against the B-tree map).
            declare
               R      : constant Natural := View.Rank;
               E_Size : constant Unsigned_64 :=
                 Unsigned_64 (View.Datatype.Elem_Size);
               G      : array (1 .. 8) of Natural := [others => 1];
               Stride : array (1 .. 8) of Natural := [others => 1];
               Outer  : Unsigned_64;
               Coord  : array (1 .. 8) of Unsigned_64 := [others => 0];
               Seg    : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
               S_Err  : Error_Kind := None;
            begin
               for D in 1 .. 8 loop
                  exit when D > R;
                  G (D) := Natural (View.Dims (D) / View.Chunk_Dims (D));
               end loop;
               Stride (R) := 1;
               for D in reverse 1 .. 8 loop
                  if D < R then
                     Stride (D) := Stride (D + 1) * G (D + 1);
                  end if;
               end loop;
               Outer := View.Total_Elems / View.Dims (R);
               Out_S :=
                 Ada.Text_IO.Text_Streams.Stream (Standard_Output);
               for O in Unsigned_64 range 0 .. Outer - 1 loop
                  --  Within-chunk offset for this outer position.
                  declare
                     Within_Lin : Unsigned_64 := 0;
                     Gout       : array (1 .. 8) of Natural :=
                       [others => 0];
                  begin
                     if R > 1 then
                        for D in 1 .. 8 loop
                           exit when D >= R;
                           Gout (D) :=
                             Natural (Coord (D) / View.Chunk_Dims (D));
                           Within_Lin :=
                             Within_Lin *
                               View.Chunk_Dims (D) +
                               (Coord (D) mod View.Chunk_Dims (D));
                        end loop;
                     end if;
                     for K in 1 .. 64 loop
                        exit when K > G (R);
                        declare
                           Idx : Natural := K;
                           Base : Unsigned_64;
                           Need : Unsigned_64;
                           Got  : Natural;
                        begin
                           if R > 1 then
                              Idx := 1;
                              for D in 1 .. 8 loop
                                 exit when D >= R;
                                 Idx := Idx +
                                   Gout (D) * Stride (D);
                              end loop;
                              Idx := Idx + (K - 1);
                           end if;
                           --  Order defense: map must match grid.
                           for D in 1 .. 8 loop
                              exit when D > R;
                              declare
                                 Want : Unsigned_64;
                              begin
                                 if D < R then
                                    Want :=
                                      Unsigned_64 (Gout (D)) *
                                      View.Chunk_Dims (D);
                                 elsif D = R then
                                    Want :=
                                      Unsigned_64 (K - 1) *
                                      View.Chunk_Dims (D);
                                 else
                                    Want := 0;
                                 end if;
                                 if Plan.Entries (Idx).Origin (D) /=
                                   Want
                                 then
                                    Put_Line (Standard_Error,
                                      "dataset: UNSUPPORTED");
                                    Hd5_Spot.Stream_File.Close (H);
                                    Set_Exit_Status (Failure);
                                    return;
                                 end if;
                              end;
                           end loop;
                           Base :=
                             Plan.Entries (Idx).Addr +
                             Within_Lin *
                               View.Chunk_Dims (R) *
                               E_Size;
                           Need := View.Chunk_Dims (R) * E_Size;
                           while Need > 0 loop
                              if Need > Unsigned_64 (Max_Read_Chunk)
                              then
                                 Got := Max_Read_Chunk;
                              else
                                 Got := Natural (Need);
                              end if;
                              Hd5_Spot.Stream_File.Read_At
                                (H, Base,
                                 Seg (1 .. Buffer_Index (Got)),
                                 S_Err);
                              exit when S_Err /= None;
                              for I in 1 .. Got loop
                                 Unsigned_8'Write
                                   (Out_S,
                                    Seg (Buffer_Index (I)));
                              end loop;
                              Base := Base + Unsigned_64 (Got);
                              Need := Need - Unsigned_64 (Got);
                           end loop;
                           exit when S_Err /= None;
                        end;
                     end loop;
                     exit when S_Err /= None;
                     if S_Err /= None then
                        Put_Line (Standard_Error, "stream failed");
                        Hd5_Spot.Stream_File.Close (H);
                        Set_Exit_Status (Failure);
                        return;
                     end if;
                     --  Odometer over outer dims 1 .. R-1.
                     if R > 1 then
                        for D in reverse 1 .. 8 loop
                           if D < R then
                              if Coord (D) + 1 < View.Dims (D) then
                                 Coord (D) := Coord (D) + 1;
                                 exit;
                              else
                                 Coord (D) := 0;
                              end if;
                           end if;
                        end loop;
                     end if;
                  end;
               end loop;
               Hd5_Spot.Stream_File.Close (H);
               return;
            end;
         end if;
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
