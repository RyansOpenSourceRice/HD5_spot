--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams.Stream_IO;
with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Interfaces.C; use Interfaces.C;
with Interfaces.C.Strings;
with System;
use type System.Address;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Dataset; use Hdf5_Spot.Dataset;
with Hdf5_Spot.Stream_File;
with Hdf5_Spot.Writer;
with Hdf5_Spot.C_API; use Hdf5_Spot.C_API;

package body Streaming_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Put_LE16 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_16)
   is
   begin
      Buf (Pos) := Unsigned_8 (V and 16#FF#);
      Buf (Pos + 1) := Unsigned_8 (Shift_Right (V, 8) and 16#FF#);
   end Put_LE16;

   procedure Put_LE32 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_32)
   is
   begin
      Put_LE16 (Buf, Pos, Unsigned_16 (V and 16#FFFF#));
      Put_LE16 (Buf, Pos + 2, Unsigned_16 (Shift_Right (V, 16) and 16#FFFF#));
   end Put_LE32;

   procedure Put_LE64 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_64)
   is
      Q : Buffer_Index := Pos;
   begin
      for I in 0 .. 7 loop
         Buf (Q) := Unsigned_8 ((Shift_Right (V, 8 * I)) and 16#FF#);
         exit when I = 7;
         Q := Q + 1;
      end loop;
   end Put_LE64;

   --  Object header v1: dataspace rank 2 [4, 6], LE int32 datatype,
   --  contiguous layout at file offset 4096.
   procedure Make_Header (Hdr : out Byte_Buffer) is
   begin
      Hdr := [others => 0];
      Hdr (1) := 1;
      Put_LE16 (Hdr, 3, 3);
      Put_LE16 (Hdr, 17, Msg_Dataspace);
      Put_LE16 (Hdr, 19, 24);
      Hdr (25) := 1;
      Hdr (26) := 2;
      Put_LE64 (Hdr, 33, 4);
      Put_LE64 (Hdr, 41, 6);
      Put_LE16 (Hdr, 49, Msg_Datatype);
      Put_LE16 (Hdr, 51, 8);
      Hdr (57) := 16#10#;
      Hdr (58) := 0;
      Put_LE32 (Hdr, 61, 4);
      Put_LE16 (Hdr, 65, Msg_Data_Layout);
      Put_LE16 (Hdr, 67, 24);
      Hdr (73) := 3;
      Hdr (74) := Layout_Contiguous;
      Put_LE64 (Hdr, 75, 4096);
      Put_LE64 (Hdr, 83, 96);
   end Make_Header;

   procedure Test_Locate (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Header (Hdr);
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = None, "locate ok, got " & Error'Image);
      Assert (View.Rank = 2, "rank 2");
      Assert (View.Dims (1) = 4 and then View.Dims (2) = 6, "dims 4x6");
      Assert (View.Total_Elems = 24, "24 elements");
      Assert (View.Datatype.Class_Code = Class_Fixed_Point
        and then View.Datatype.Elem_Size = 4
        and then not View.Datatype.Big_Endian, "int32 LE");
      Assert (View.Data_Offset = 4096 and then View.Data_Size = 96,
        "data at 4096 size 96");
   end Test_Locate;

   procedure Test_Chunked_Unsupported (T : in out Case_T) is
      pragma Unreferenced (T);
      Hdr : Byte_Buffer (1 .. 128);
      View : Dataset_View;
      Error : Error_Kind;
   begin
      Make_Header (Hdr);
      Hdr (74) := Layout_Chunked;
      Locate (Hdr, Hdr'First, 8, 8, View, Error);
      Assert (Error = Unsupported, "chunked is Unsupported, never misread");
   end Test_Chunked_Unsupported;

   procedure Test_Read_Plan (T : in out Case_T) is
      pragma Unreferenced (T);
      Cur : Read_Cursor := Start_Reads (4096, 96);
      Seg_Offset : File_Offset;
      Len : Natural;
      Seg_Err : Error_Kind;
   begin
      Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
      Assert (Seg_Err = None and then Seg_Offset = 4096 and then Len = 40,
        "segment 1");
      Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
      Assert (Seg_Err = None and then Seg_Offset = 4136 and then Len = 40,
        "segment 2");
      Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
      Assert (Seg_Err = None and then Seg_Offset = 4176 and then Len = 16,
        "segment 3");
      Assert (Is_Done (Cur), "plan done");
      Next_Segment (Cur, 40, Seg_Offset, Len, Seg_Err);
      Assert (Seg_Err = Truncated, "empty plan is Truncated");
   end Test_Read_Plan;

   procedure Test_Stream_File (T : in out Case_T) is
      pragma Unreferenced (T);
      use Ada.Streams.Stream_IO;
      F : File_Type;
      Name : constant String := "test_stream_tmp.bin";
      FH : Stream_File.Handle;
      F_Err : Error_Kind;
      Head : Byte_Buffer (1 .. 64);
      Size : File_Offset;
   begin
      Create (F, Out_File, Name);
      for I in 1 .. 256 loop
         Unsigned_8'Write (Stream (F), Unsigned_8 (I mod 251));
      end loop;
      Close (F);

      Stream_File.Open_Read (Name, FH, F_Err);
      Assert (F_Err = None, "open ok");
      Stream_File.File_Size (FH, Size, F_Err);
      Assert (F_Err = None and then Size = 256, "size 256");
      Stream_File.Read_At (FH, 100, Head, F_Err);
      Assert (F_Err = None, "read_at ok");
      Assert (Head (Head'First) = Unsigned_8 (101 mod 251)
        and then Head (64) = Unsigned_8 (164 mod 251), "read_at content");
      Stream_File.Read_At (FH, 0, Head (1 .. 16), F_Err);
      Assert (F_Err = None
        and then Head (1) = Unsigned_8 (1 mod 251)
        and then Head (16) = Unsigned_8 (16 mod 251),
        "zero-offset read (regression)");
      Stream_File.Read_At (FH, 250, Head, F_Err);
      Assert (F_Err = Io_Error, "short read is Io_Error");
      Stream_File.Close (FH);
      Assert (not Stream_File.Is_Open (FH), "closed");
   end Test_Stream_File;

   procedure Test_Writer_Guards (T : in out Case_T) is
      pragma Unreferenced (T);
      W_Buf : Byte_Buffer (1 .. 64) := [others => 0];
      W_Last : Natural := 0;
      W_Err : Error_Kind;
   begin
      --  The stub shapes are gone: the writer encodes for real now
      --  (full coverage lives in Writer_Cases). Here only the
      --  argument guards get a poke.
      Writer.Encode_Superblock (W_Buf, W_Last, 100, 48, W_Err);
      Assert (W_Err = None and then W_Last = 48, "superblock encodes");
      W_Last := 0;
      Writer.Encode_Superblock (W_Buf (1 .. 40), W_Last, 100, 48, W_Err);
      Assert (W_Err = No_Space, "short buffer refused");
   end Test_Writer_Guards;

   procedure Test_C_API (T : in out Case_T) is
      pragma Unreferenced (T);
      use Strings;
      Path_C : chars_ptr := New_String ("test_stream_tmp.bin");
      H_I : aliased int := 0;
      Rc : int;
      Dest : Byte_Buffer (1 .. 16) := [others => 0];
   begin
      Rc := Hdf5_Open (Path_C, H_I'Access);
      Assert (Rc = HDF5_OK and then H_I > 0, "c open");
      Free (Path_C);
      Rc := Hdf5_Read_At (H_I, 10, Dest'Address, 16);
      Assert (Rc = HDF5_OK
        and then Dest (1) = Unsigned_8 (11 mod 251), "c read");
      Assert (Hdf5_Last_Error /= Null_Ptr, "error text available");
      Rc := Hdf5_Close (H_I);
      Assert (Rc = HDF5_OK, "c close");
      Rc := Hdf5_Read_At (H_I, 0, Dest'Address, 16);
      Assert (Rc = HDF5_NOT_OPEN, "read after close rejected");
      Rc := Hdf5_Read_At (999, 0, System.Null_Address, 16);
      Assert (Rc = HDF5_BAD_HANDLE, "null buffer rejected");
   end Test_C_API;

   Loc_Case    : aliased Runner.Test_Case;
   Chunk_Case  : aliased Runner.Test_Case;
   Plan_Case   : aliased Runner.Test_Case;
   Stream_Case : aliased Runner.Test_Case;
   Write_Case   : aliased Runner.Test_Case;
   C_Case      : aliased Runner.Test_Case;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      Runner.Create (Loc_Case, "locate", Test_Locate'Access);
      Runner.Create (Chunk_Case, "chunked unsupported",
        Test_Chunked_Unsupported'Access);
      Runner.Create (Plan_Case, "read plan", Test_Read_Plan'Access);
      Runner.Create (Stream_Case, "stream file", Test_Stream_File'Access);
      Runner.Create (Write_Case, "writer guards", Test_Writer_Guards'Access);
      Runner.Create (C_Case, "C API", Test_C_API'Access);
      S.Add_Test (Loc_Case'Access);
      S.Add_Test (Chunk_Case'Access);
      S.Add_Test (Plan_Case'Access);
      S.Add_Test (Stream_Case'Access);
      S.Add_Test (Write_Case'Access);
      S.Add_Test (C_Case'Access);
      return S;
   end Suite;

end Streaming_Cases;
