--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Superblock tests: synthetic v0/v2 heads parse, bad signature,
--  bad version, and bad sizes are rejected without raising.

with Ada.Text_IO; use Ada.Text_IO;
with Interfaces; use Interfaces;
with Hd5_Spot; use Hd5_Spot;
with Hd5_Spot.Superblock; use Hd5_Spot.Superblock;

procedure Test_Superblock is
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

   procedure Put_LE64 (Buf : in out Byte_Buffer; Pos : Buffer_Index;
                       V : Unsigned_64) is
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

   Head : Byte_Buffer (1 .. 512) := [others => 0];
   View : Superblock_View;
   Error : Error_Kind;

begin
   --  v2 head: sig + ver(2) + so(8) + sl(8) + flags(0) +
   --  base(0) + ext(-1) + eof + root.
   Head (1 .. 8) := Signature;
   Head (9) := 2;
   Head (10) := 8;
   Head (11) := 8;
   Head (12) := 0;
   Put_LE64 (Head, 13, 0);
   Put_LE64 (Head, 21, Unsigned_64'Last);
   Put_LE64 (Head, 29, 1024);
   Put_LE64 (Head, 37, 512);
   Parse (Head, Head'First, View, Error);
   Check ("v2 parses", Error = None);
   Check ("v2 version", View.Version = 2);
   Check ("v2 sizes", View.Size_Of_Offsets = 8
     and then View.Size_Of_Lengths = 8);
   Check ("v2 eof", View.End_Of_File_Address = 1024);
   Check ("v2 root", View.Root_Header_Address = 512);

   --  v0 head: sig + ver(0) + fssv(0) + rgv(0) + res + shv(0) +
   --  so(8) + sl(8) + res + leafK + intK + flags + addresses.
   Head := [others => 0];
   Head (1 .. 8) := Signature;
   Head (9) := 0;
   Head (14) := 8;
   Head (15) := 8;
   Put_LE64 (Head, 25, 0);
   Put_LE64 (Head, 33, Unsigned_64'Last);
   Put_LE64 (Head, 41, 2048);
   Put_LE64 (Head, 49, 0);
   Put_LE64 (Head, 57, 800);
   Parse (Head, Head'First, View, Error);
   Check ("v0 parses", Error = None);
   Check ("v0 version", View.Version = 0);
   Check ("v0 eof", View.End_Of_File_Address = 2048);
   Check ("v0 root", View.Root_Header_Address = 800);

   --  Bad signature.
   Head := [others => 0];
   Parse (Head, Head'First, View, Error);
   Check ("bad signature", Error = Bad_Signature);

   --  Bad version (v1 was never used).
   Head (1 .. 8) := Signature;
   Head (9) := 1;
   Parse (Head, Head'First, View, Error);
   Check ("bad version", Error = Bad_Version);

   --  Bad sizes.
   Head (9) := 2;
   Head (10) := 3;
   Head (11) := 8;
   Parse (Head, Head'First, View, Error);
   Check ("bad sizes", Error = Bad_Version);

   if Fail > 0 then
      raise Program_Error with "test_superblock failed";
   end if;
   Put_Line ("PASS test_superblock");
end Test_Superblock;
