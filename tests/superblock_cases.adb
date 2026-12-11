--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

with AUnit.Test_Caller;
with AUnit.Assertions; use AUnit.Assertions;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.Superblock; use Hdf5_Spot.Superblock;

package body Superblock_Cases is

   package Runner is new AUnit.Test_Caller (Case_T);

   procedure Put_LE64 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_64)
   is
      X : Unsigned_64 := V;
      Q : Buffer_Index := Pos;
   begin
      for I in 0 .. 7 loop
         Buf (Q) := Unsigned_8 (X and 16#FF#);
         X := Shift_Right (X, 8);
         exit when I = 7;
         Q := Q + 1;
      end loop;
   end Put_LE64;

   procedure Make_V2 (Head : out Byte_Buffer) is
   begin
      Head := [others => 0];
      Head (1 .. 8) := Signature;
      Head (9) := 2;
      Head (10) := 8;
      Head (11) := 8;
      Head (12) := 0;
      Put_LE64 (Head, 13, 0);
      Put_LE64 (Head, 21, Unsigned_64'Last);
      Put_LE64 (Head, 29, 1024);
      Put_LE64 (Head, 37, 512);
   end Make_V2;

   procedure Test_V2_Parses (T : in out Case_T) is
      pragma Unreferenced (T);
      Head : Byte_Buffer (1 .. 512) := [others => 0];
      View : Superblock_View;
      Error : Error_Kind;
   begin
      Make_V2 (Head);
      Parse (Head, Head'First, View, Error);
      Assert (Error = None, "v2 parses, got " & Error'Image);
      Assert (View.Version = 2, "version 2");
      Assert (View.Size_Of_Offsets = 8 and then View.Size_Of_Lengths = 8,
        "offset/length sizes 8");
      Assert (View.End_Of_File_Address = 1024, "eof address");
      Assert (View.Root_Header_Address = 512, "root header address");
   end Test_V2_Parses;

   procedure Test_V0_Parses (T : in out Case_T) is
      pragma Unreferenced (T);
      Head : Byte_Buffer (1 .. 512);
      View : Superblock_View;
      Error : Error_Kind;

      procedure Make_V0 (H : out Byte_Buffer) is
      begin
         H := [others => 0];
         H (1 .. 8) := Signature;
         H (9) := 0;
         H (14) := 8;
         H (15) := 8;
         Put_LE64 (H, 25, 0);
         Put_LE64 (H, 33, Unsigned_64'Last);
         Put_LE64 (H, 41, 2048);
         Put_LE64 (H, 49, 0);
         Put_LE64 (H, 57, 0);
         Put_LE64 (H, 65, 800);
      end Make_V0;
   begin
      Make_V0 (Head);
      Parse (Head, Head'First, View, Error);
      Assert (Error = None, "v0 parses, got " & Error'Image);
      Assert (View.Version = 0, "version 0");
      Assert (View.End_Of_File_Address = 2048, "eof address");
      Assert (View.Root_Header_Address = 800, "root header address");
   end Test_V0_Parses;

   procedure Test_Bad_Signature (T : in out Case_T) is
      pragma Unreferenced (T);
      Head : Byte_Buffer (1 .. 512) := [others => 0];
      View : Superblock_View;
      Error : Error_Kind;
   begin
      Parse (Head, Head'First, View, Error);
      Assert (Error = Bad_Signature, "zeroed head is Bad_Signature");
   end Test_Bad_Signature;

   procedure Test_Bad_Version (T : in out Case_T) is
      pragma Unreferenced (T);
      Head : Byte_Buffer (1 .. 512) := [others => 0];
      View : Superblock_View;
      Error : Error_Kind;
   begin
      Head (1 .. 8) := Signature;
      Head (9) := 1;
      Parse (Head, Head'First, View, Error);
      Assert (Error = Bad_Version, "v1 is Bad_Version");
   end Test_Bad_Version;

   procedure Test_Bad_Sizes (T : in out Case_T) is
      pragma Unreferenced (T);
      Head : Byte_Buffer (1 .. 512) := [others => 0];
      View : Superblock_View;
      Error : Error_Kind;
   begin
      Head (1 .. 8) := Signature;
      Head (9) := 2;
      Head (10) := 3;
      Head (11) := 8;
      Parse (Head, Head'First, View, Error);
      Assert (Error = Bad_Version, "size 3 is Bad_Version");
   end Test_Bad_Sizes;

   V2_Case   : aliased Runner.Test_Case;
   V0_Case   : aliased Runner.Test_Case;
   Sig_Case  : aliased Runner.Test_Case;
   Ver_Case  : aliased Runner.Test_Case;
   Size_Case : aliased Runner.Test_Case;

   function Suite return Access_Test_Suite is
      S : constant Access_Test_Suite := New_Suite;
   begin
      Runner.Create (V2_Case, "v2 parses", Test_V2_Parses'Access);
      Runner.Create (V0_Case, "v0 parses", Test_V0_Parses'Access);
      Runner.Create (Sig_Case, "bad signature", Test_Bad_Signature'Access);
      Runner.Create (Ver_Case, "bad version", Test_Bad_Version'Access);
      Runner.Create (Size_Case, "bad sizes", Test_Bad_Sizes'Access);
      S.Add_Test (V2_Case'Access);
      S.Add_Test (V0_Case'Access);
      S.Add_Test (Sig_Case'Access);
      S.Add_Test (Ver_Case'Access);
      S.Add_Test (Size_Case'Access);
      return S;
   end Suite;

end Superblock_Cases;
