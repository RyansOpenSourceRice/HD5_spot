--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;
with Hd5_Spot.Groups;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;
with Hd5_Spot.Symbol; use Hd5_Spot.Symbol;
with Hd5_Spot.Writer; use Hd5_Spot.Writer;

package body Writer_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Test_Jenkins_Vector (T : in out Case_T) is
      pragma Unreferenced (T);
      --  First 44 bytes of a real v2 superblock (h5py file):
      --  checksum must equal the stored trailing word.
      Sb : constant Byte_Buffer (1 .. 44) :=
        [16#89#, 16#48#, 16#44#, 16#46#,
         16#0D#, 16#0A#, 16#1A#, 16#0A#,
         16#02#, 16#08#, 16#08#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#,
         16#FF#, 16#FF#, 16#FF#, 16#FF#,
         16#FF#, 16#FF#, 16#FF#, 16#FF#,
         16#18#, 16#08#, 16#00#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#,
         16#30#, 16#00#, 16#00#, 16#00#,
         16#00#, 16#00#, 16#00#, 16#00#];
   begin
      Assert (Jenkins_Lookup3 (Sb) = 16#F8AD1FB8#,
        "third-party checksum vector");
   end Test_Jenkins_Vector;

   procedure Test_Superblock_Bytes (T : in out Case_T) is
      pragma Unreferenced (T);
      Buf   : Byte_Buffer (1 .. 512) := [others => 0];
      Head  : Byte_Buffer (1 .. 48) := [others => 0];
      Last  : Natural := 0;
      Super : Superblock_View;
      Error : Error_Kind;
      Sum   : Unsigned_32;
   begin
      Encode_Superblock (Head, Last, 1224, 48, Error);
      Assert (Error = None, "encode ok, got " & Error'Image);
      Assert (Last = 48, "48 bytes");
      Assert (Head (1 .. 8) = Signature, "signature");
      Assert (Head (9) = 2, "version 2");
      Assert (Head (10) = 8 and then Head (11) = 8, "sizes 8/8");
      Buf (1 .. 48) := Head;
      Parse (Buf, Buf'First, Super, Error);
      Assert (Error = None, "reader parses it, got " & Error'Image);
      Assert (Super.Version = 2, "version round trip");
      Assert (Super.Size_Of_Offsets = 8, "offset size");
      Assert (Super.Size_Of_Lengths = 8, "length size");
      Assert (Super.End_Of_File_Address = 1224, "eof round trip");
      Assert (Super.Root_Header_Address = 48, "root round trip");
      Sum := Jenkins_Lookup3 (Head (1 .. 44));
      Assert (Sum = Get_U32_LE (Head, 45), "checksum covers head");
   end Test_Superblock_Bytes;

   procedure Test_Plan_Layout (T : in out Case_T) is
      pragma Unreferenced (T);
      Dims   : Dim_Array := [others => 0];
      Layout : File_Layout;
      Error  : Error_Kind;
   begin
      Dims (1) := 4;
      Dims (2) := 6;
      Plan_Dataset_File (5, 2, Dims, 0, 16#08#, 4, 96, Layout, Error);
      Assert (Error = None, "plan ok, got " & Error'Image);
      Assert (Layout.Root_Addr = 48, "root");
      Assert (Layout.Btree_Addr = 88, "btree");
      Assert (Layout.Snod_Addr = 88 + 544, "snod");
      Assert (Layout.Heap_Addr = 88 + 544 + 328, "heap");
      Assert (Layout.Heap_Seg = 88 + 544 + 328 + 32, "heap segment");
      Assert (Layout.Heap_Seg_Len = 8 + 8 + 16, "segment size");
      Assert (Layout.Dset_Addr = 88 + 544 + 328 + 32 + 32, "dataset");
      Assert (Layout.Data_Addr = 88 + 544 + 328 + 32 + 32 + 104,
        "data");
      Assert (Layout.Data_Size = 96, "data size");
      Assert (Layout.Eof_At = 88 + 544 + 328 + 32 + 32 + 104 + 96,
        "eof");
      Assert (Layout.Meta_End = Layout.Data_Addr, "meta end");
   end Test_Plan_Layout;

   procedure Test_Heap_Bytes (T : in out Case_T) is
      pragma Unreferenced (T);
      Buf   : Byte_Buffer (1 .. 64) := [others => 0];
      Last  : Natural := 0;
      Head  : Heap_Head;
      Name  : Byte_Buffer (1 .. Max_Name_Len);
      Len   : Natural;
      Error : Error_Kind;
   begin
      Encode_Heap (Buf, Last, "hi", 500, Error);
      Assert (Error = None, "encode ok, got " & Error'Image);
      Assert (Buf (1 .. 4) = Heap_Signature, "HEAP sig");
      Parse_Heap_Head (Buf, Buf'First, 8, 8, Head, Error);
      Assert (Error = None, "reader parses it");
      Assert (Head.Data_Size = 8 + 8 + 16, "segment size");
      Assert (Head.Data_Addr = 500, "segment address");
      Heap_Name (Buf (41 .. 48), Name, Len, Error);
      Assert (Error = None and then Len = 2, "name found");
      Assert (Name (1) = Character'Pos ('h')
        and then Name (2) = Character'Pos ('i'), "hi bytes");
   end Test_Heap_Bytes;

   procedure Test_Btree_Bytes (T : in out Case_T) is
      pragma Unreferenced (T);
      Buf   : Byte_Buffer (1 .. 544) := [others => 0];
      Last  : Natural := 0;
      Head  : Btree_Head;
      Key   : Unsigned_64;
      Child : File_Offset;
      Error : Error_Kind;
   begin
      Encode_Btree_1 (Buf, Last, 632, 8, Error);
      Assert (Error = None, "encode ok, got " & Error'Image);
      Assert (Last = 544, "K-sized node");
      Assert (Buf (1 .. 4) = Btree_Signature, "TREE sig");
      Parse_Btree_Head (Buf, Buf'First, Head, Error);
      Assert (Error = None, "reader parses it");
      Assert (Head.Node_Type = 0 and then Head.Level = 0
        and then Head.Entries_Used = 1, "leaf, one entry");
      Btree_Entry (Buf, Buf'First, 0, 1, 8, 8, Key, Child, Error);
      Assert (Error = None and then Key = 0 and then Child = 632,
        "key 0, child snod");
      Assert (Get_Offset_LE (Buf, 41, 8) = 8, "key1 is name offset");
   end Test_Btree_Bytes;

   procedure Test_Snod_Bytes (T : in out Case_T) is
      pragma Unreferenced (T);
      Buf   : Byte_Buffer (1 .. 328) := [others => 0];
      Last  : Natural := 0;
      Count : Natural;
      Name_Off : Unsigned_64;
      Hdr   : File_Offset;
      Cache : Unsigned_8;
      Error : Error_Kind;
   begin
      Encode_Snod_1 (Buf, Last, 8, 728, Error);
      Assert (Error = None, "encode ok, got " & Error'Image);
      Assert (Last = 328, "K-sized node");
      Assert (Buf (1 .. 4) = Snod_Signature, "SNOD sig");
      Parse_Snod_Head (Buf, Buf'First, Count, Error);
      Assert (Error = None and then Count = 1, "one entry");
      Snod_Entry (Buf, Buf'First, 0, 1, 8, Name_Off, Hdr, Cache, Error);
      Assert (Error = None, "entry parses");
      Assert (Name_Off = 8 and then Hdr = 728 and then Cache = 0,
        "name, header, no cache");
   end Test_Snod_Bytes;

   procedure Test_Dataset_Header (T : in out Case_T) is
      pragma Unreferenced (T);
      Buf   : Byte_Buffer (1 .. 256) := [others => 0];
      Last  : Natural := 0;
      Dims  : Dim_Array := [others => 0];
      View  : Dataset_View;
      Error : Error_Kind;
   begin
      Dims (1) := 4;
      Dims (2) := 6;
      Encode_Dataset_Header
        (Buf, Last, 2, Dims, 0, 16#08#, 4, 1128, 96, Error);
      Assert (Error = None, "encode ok, got " & Error'Image);
      Locate (Buf (1 .. Last), Buf'First, 8, 8, View, Error);
      Assert (Error = None, "reader locates it, got " & Error'Image);
      Assert (View.Rank = 2, "rank 2");
      Assert (View.Dims (1) = 4 and then View.Dims (2) = 6, "dims");
      Assert (View.Datatype.Class_Code = Class_Fixed_Point
        and then View.Datatype.Elem_Size = 4, "int32 le");
      Assert (View.Data_Offset = 1128 and then View.Data_Size = 96,
        "data range");
   end Test_Dataset_Header;

   procedure Test_Refusals (T : in out Case_T) is
      pragma Unreferenced (T);
      Dims   : Dim_Array := [others => 0];
      Layout : File_Layout;
      Error  : Error_Kind;
   begin
      Dims (1) := 4;
      Dims (2) := 6;
      Plan_Dataset_File (0, 2, Dims, 0, 16#08#, 4, 96, Layout, Error);
      Assert (Error = Bad_Layout, "empty name rejected");
      Plan_Dataset_File (300, 2, Dims, 0, 16#08#, 4, 96, Layout, Error);
      Assert (Error = Bad_Layout, "long name rejected");
      Dims (1) := 0;
      Plan_Dataset_File (5, 2, Dims, 0, 16#08#, 4, 96, Layout, Error);
      Assert (Error = Bad_Layout, "zero dim rejected");
      Dims (1) := 4;
      Plan_Dataset_File (5, 2, Dims, 0, 16#08#, 4, 95, Layout, Error);
      Assert (Error = Bad_Layout, "size mismatch rejected");
      Plan_Dataset_File (5, 2, Dims, 9, 16#08#, 4, 96, Layout, Error);
      Assert (Error = Unsupported, "bad class refused");
      Plan_Dataset_File (5, 2, Dims, 1, 16#20#, 2, 96, Layout, Error);
      Assert (Error = Unsupported, "half float refused");
      Plan_Dataset_File (5, 2, Dims, 1, 16#00#, 4, 96, Layout, Error);
      Assert (Error = Unsupported, "flag mismatch refused");
      declare
         Small : Byte_Buffer (1 .. 40) := [others => 0];
         S_Last : Natural := 0;
      begin
         Encode_Superblock (Small, S_Last, 100, 48, Error);
         Assert (Error = No_Space, "small buffer refused");
      end;
   end Test_Refusals;

   procedure Test_Round_Trip_File (T : in out Case_T) is
      pragma Unreferenced (T);
      Dims  : Dim_Array := [others => 0];
      Total : constant := 257 * 1024;
      Data  : Byte_Buffer (1 .. Total * 4);
      Got   : Byte_Buffer (1 .. Total * 4);
      Head  : Byte_Buffer (1 .. 512) := [others => 0];
      Super : Superblock_View;
      Addr  : File_Offset;
      Hdr   : Byte_Buffer (1 .. 4096);
      Hdr_Total : Natural;
      View  : Dataset_View;
      Cur   : Read_Cursor;
      Seg_At : File_Offset;
      Seg_Len : Natural;
      Seg_Err : Error_Kind;
      Off     : Natural := 0;
      H     : Hd5_Spot.Stream_File.Handle;
      Error : Error_Kind;
   begin
      --  257 x 1024 int32 values: two streaming chunks through
      --  the writer, one segment plan back through the reader.
      Dims (1) := 257;
      Dims (2) := 1024;
      for I in 1 .. Total loop
         Data (4 * I - 3) := Unsigned_8 (I mod 251);
         Data (4 * I - 2) := 0;
         Data (4 * I - 1) := 0;
         Data (4 * I) := 0;
      end loop;
      Hd5_Spot.Groups.Create_Dataset_File
        ("test_write_tmp.h5", "big", 2, Dims, 0, 16#08#, 4,
         Data, Error);
      Assert (Error = None, "write ok, got " & Error'Image);
      Hd5_Spot.Stream_File.Open_Read ("test_write_tmp.h5", H, Error);
      Assert (Error = None, "reopen ok");
      Hd5_Spot.Stream_File.Read_At (H, 0, Head, Error);
      Assert (Error = None, "head read ok");
      Parse (Head, Head'First, Super, Error);
      Assert (Error = None and then Super.Version = 2,
        "v2 superblock round trip");
      Hd5_Spot.Groups.Resolve_Path
        (H, Super.Root_Header_Address,
         Super.Size_Of_Offsets, Super.Size_Of_Lengths,
         "/big", Addr, Error);
      Assert (Error = None, "resolve ok, got " & Error'Image);
      Hd5_Spot.Groups.Read_Header
        (H, Addr, Super.Size_Of_Offsets, Super.Size_Of_Lengths,
         Hdr, Hdr_Total, Error);
      Assert (Error = None, "header ok");
      Locate (Hdr (1 .. Hdr_Total), Hdr'First,
        Super.Size_Of_Offsets, Super.Size_Of_Lengths, View, Error);
      Assert (Error = None, "locate ok, got " & Error'Image);
      Assert (View.Data_Size = Data'Length, "size round trip");
      Cur := Start_Reads (View.Data_Offset, View.Data_Size);
      Got := [others => 0];
      Off := 0;
      while not Is_Done (Cur) loop
         Next_Segment (Cur, Max_Read_Chunk, Seg_At, Seg_Len, Seg_Err);
         exit when Seg_Err /= None;
         Hd5_Spot.Stream_File.Read_At
           (H, Seg_At,
            Got (Got'First + Off .. Got'First + Off + Seg_Len - 1), Error);
         exit when Error /= None;
         Off := Off + Seg_Len;
      end loop;
      Hd5_Spot.Stream_File.Close (H);
      Assert (Seg_Err = None and then Error = None, "stream ok");
      Assert (Got = Data, "bytes round trip");
   end Test_Round_Trip_File;

   Jenkins_Case : aliased Runner.Test_Case;
   Sb_Case      : aliased Runner.Test_Case;
   Plan_Case    : aliased Runner.Test_Case;
   Heap_Case    : aliased Runner.Test_Case;
   Btree_Case   : aliased Runner.Test_Case;
   Snod_Case    : aliased Runner.Test_Case;
   Dset_Case    : aliased Runner.Test_Case;
   Rej_Case     : aliased Runner.Test_Case;
   Rt_Case      : aliased Runner.Test_Case;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      Runner.Create (Jenkins_Case, "jenkins vector",
        Test_Jenkins_Vector'Access);
      Runner.Create (Sb_Case, "superblock bytes",
        Test_Superblock_Bytes'Access);
      Runner.Create (Plan_Case, "plan layout", Test_Plan_Layout'Access);
      Runner.Create (Heap_Case, "heap bytes", Test_Heap_Bytes'Access);
      Runner.Create (Btree_Case, "btree bytes",
        Test_Btree_Bytes'Access);
      Runner.Create (Snod_Case, "snod bytes", Test_Snod_Bytes'Access);
      Runner.Create (Dset_Case, "dataset header",
        Test_Dataset_Header'Access);
      Runner.Create (Rej_Case, "refusals", Test_Refusals'Access);
      Runner.Create (Rt_Case, "round trip file",
        Test_Round_Trip_File'Access);
      S.Add_Test (Jenkins_Case'Access);
      S.Add_Test (Sb_Case'Access);
      S.Add_Test (Plan_Case'Access);
      S.Add_Test (Heap_Case'Access);
      S.Add_Test (Btree_Case'Access);
      S.Add_Test (Snod_Case'Access);
      S.Add_Test (Dset_Case'Access);
      S.Add_Test (Rej_Case'Access);
      S.Add_Test (Rt_Case'Access);
      return S;
   end Suite;

end Writer_Cases;
