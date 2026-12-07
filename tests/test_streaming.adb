--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Streaming tests: synthetic object-header walk, chunked read plan,
--  Stream_File round-trip through a temp file, writer stubs, and the
--  C API open/read/close path. No whole-file loads anywhere.

with Ada.Text_IO; use Ada.Text_IO;
with Ada.Streams.Stream_IO;
with Interfaces; use Interfaces;
with Interfaces.C; use Interfaces.C;
with Interfaces.C.Strings;
use type Interfaces.C.Strings.chars_ptr;
with System;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Writer;
with Hd5_Spot.C_API; use Hd5_Spot.C_API;

procedure Test_Streaming is
   Fail : Natural := 0;

   procedure Check (Name : String; Ok : Boolean) is
   begin
      if Ok then
         Put_Line ("ok   " & Name);
      else
         Put_Line ("FAIL " & Name);
         Fail := Fail + 1;
      end if;
   end Check;

   procedure Put_LE16 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_16) is
   begin
      Buf (Pos) := Unsigned_8 (V and 16#FF#);
      Buf (Pos + 1) := Unsigned_8 (Shift_Right (V, 8) and 16#FF#);
   end Put_LE16;

   procedure Put_LE32 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_32) is
   begin
      Put_LE16 (Buf, Pos, Unsigned_16 (V and 16#FFFF#));
      Put_LE16 (Buf, Pos + 2, Unsigned_16 (Shift_Right (V, 16) and 16#FFFF#));
   end Put_LE32;

   procedure Put_LE64 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_64) is
      Q : Buffer_Index := Pos;
   begin
      for I in 0 .. 7 loop
         Buf (Q) := Unsigned_8 ((Shift_Right (V, 8 * I)) and 16#FF#);
         exit when I = 7;
         Q := Q + 1;
      end loop;
   end Put_LE64;

   Hdr  : Byte_Buffer (1 .. 128) := [others => 0];
   View : Dataset_View;
   Error : Error_Kind;

   Cur   : Read_Cursor;
   Seg_Offset    : File_Offset;
   Len   : Natural;
   Seg_Err : Error_Kind;

   FH   : Stream_File.Handle;
   F_Err : Error_Kind;
   Head : Byte_Buffer (1 .. 64);
   Size : File_Offset;

   W_Buf : Byte_Buffer (1 .. 64) := [others => 0];
   W_Last : Natural := 0;
   W_Err : Error_Kind;
   Dims_1 : constant Dim_Array := [others => 1];

   use type System.Address;
begin
   --  Object header v1: 3 messages (dataspace rank 2 [4, 6],
   --  LE int32 datatype, contiguous layout at file offset 4096).
   Hdr (1) := 1;
   Put_LE16 (Hdr, 3, 3);
   --  Message 1 at 13: dataspace, body 24 bytes.
   Put_LE16 (Hdr, 13, Msg_Dataspace);
   Put_LE16 (Hdr, 15, 24);
   Hdr (21) := 1;
   Hdr (22) := 2;
   Put_LE32 (Hdr, 29, 4);
   Put_LE32 (Hdr, 33, 4);
   Put_LE32 (Hdr, 37, 6);
   Put_LE32 (Hdr, 41, 6);
   --  Message 2 at 45: datatype fixed-point LE, size 4.
   Put_LE16 (Hdr, 45, Msg_Datatype);
   Put_LE16 (Hdr, 47, 8);
   Hdr (53) := 16#10#;
   Hdr (54) := 0;
   Put_LE32 (Hdr, 57, 4);
   --  Message 3 at 61: contiguous layout, address 4096.
   Put_LE16 (Hdr, 61, Msg_Data_Layout);
   Put_LE16 (Hdr, 63, 12);
   Hdr (69) := 3;
   Hdr (70) := 2;
   Hdr (71) := Layout_Contiguous;
   Put_LE64 (Hdr, 73, 4096);

   Locate (Hdr, Hdr'First, View, Error);
   Check ("locate ok", Error = None);
   Check ("rank 2", View.Rank = 2);
   Check ("dims 4x6", View.Dims (1) = 4 and then View.Dims (2) = 6);
   Check ("24 elems", View.Total_Elems = 24);
   Check ("int32 LE", View.Datatype.Class_Code = Class_Fixed_Point
     and then View.Datatype.Elem_Size = 4
     and then not View.Datatype.Big_Endian);
   Check ("data at 4096 size 96",
     View.Data_Offset = 4096 and then View.Data_Size = 96);

   --  Chunked layout is Unsupported, never a misread.
   Hdr (71) := Layout_Chunked;
   Locate (Hdr, Hdr'First, View, Error);
   Check ("chunked unsupported", Error = Unsupported);
   Hdr (71) := Layout_Contiguous;

   --  Streaming plan: 96 bytes in 40-byte wants -> 40/40/16.
   Cur := Start_Reads (4096, 96);
   Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
   Check ("seg1", Seg_Err = None and then Seg_Offset = 4096 and then Len = 40);
   Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
   Check ("seg2", Seg_Err = None and then Seg_Offset = 4136 and then Len = 40);
   Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
   Check ("seg3", Seg_Err = None and then Seg_Offset = 4176 and then Len = 16);
   Check ("plan done", Is_Done (Cur));
   Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
   Check ("empty plan truncated", Seg_Err = Truncated);

   --  Stream_File round-trip through a temp file.
   declare
      F : Ada.Streams.Stream_IO.File_Type;
      Name : constant String := "test_stream_tmp.bin";
   begin
      Ada.Streams.Stream_IO.Create (F, Ada.Streams.Stream_IO.Out_File, Name);
      for I in 1 .. 256 loop
         Unsigned_8'Write
           (Ada.Streams.Stream_IO.Stream (F), Unsigned_8 (I mod 251));
      end loop;
      Ada.Streams.Stream_IO.Close (F);

      Stream_File.Open_Read (Name, FH, F_Err);
      Check ("stream open", F_Err = None);
      Stream_File.File_Size (FH, Size, F_Err);
      Check ("stream size 256", F_Err = None and then Size = 256);
      Stream_File.Read_At (FH, 100, Head (1 .. 64), F_Err);
      Check ("read_at ok", F_Err = None);
      Check ("read_at content",
        Head (1) = Unsigned_8 (101 mod 251)
        and then Head (64) = Unsigned_8 (164 mod 251));
      Stream_File.Read_At (FH, 0, Head (1 .. 16), F_Err);
      Check ("read_at zero offset", F_Err = None
        and then Head (1) = Unsigned_8 (1 mod 251)
        and then Head (16) = Unsigned_8 (16 mod 251));
      Stream_File.Read_At (FH, 250, Head (1 .. 64), F_Err);
      Check ("short read io_error", F_Err = Io_Error);
      Stream_File.Close (FH);
      Check ("closed", not Stream_File.Is_Open (FH));
   end;

   --  Writer stubs report Unsupported in Phase 1.
   Writer.Encode_Superblock (W_Buf, W_Last, W_Err);
   Check ("writer superblock unsupported", W_Err = Unsupported);
   Writer.Append_Contiguous_Dataset
     (W_Buf, W_Last, 1, Dims_1, W_Err);
   Check ("writer dataset unsupported", W_Err = Unsupported);

   --  C API: open/read/close + error text.
   declare
      Path_C : Strings.chars_ptr := Strings.New_String ("test_stream_tmp.bin");
      H_I : aliased int := 0;
      Rc : int;
      Dest : Byte_Buffer (1 .. 16) := [others => 0];
   begin
      Rc := Hd5_Open (Path_C, H_I'Access);
      Check ("c open", Rc = HD5_OK and then H_I > 0);
      Strings.Free (Path_C);
      Rc := Hd5_Read_At (H_I, 10, Dest'Address, 16);
      Check ("c read", Rc = HD5_OK
        and then Dest (1) = Unsigned_8 (11 mod 251));
      Check ("c error text", Hd5_Last_Error /= Strings.Null_Ptr);
      Rc := Hd5_Close (H_I);
      Check ("c close", Rc = HD5_OK);
      Rc := Hd5_Read_At (H_I, 0, Dest'Address, 16);
      Check ("c read after close", Rc = HD5_NOT_OPEN);
      Rc := Hd5_Read_At (999, 0, System.Null_Address, 16);
      Check ("c null buf rejected", Rc = HD5_BAD_HANDLE);
   end;

   if Fail > 0 then
      raise Program_Error with "test_streaming failed";
   end if;
   Put_Line ("PASS test_streaming");
end Test_Streaming;
