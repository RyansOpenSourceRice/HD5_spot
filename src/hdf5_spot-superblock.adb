--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hdf5_Spot.Superblock is

   procedure Parse
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      View  : out Superblock_View;
      Error : out Error_Kind)
   is
      V     : Unsigned_8;
      S_Off : Natural;
      S_Len : Natural;
      Base  : Unsigned_64;
      Eof   : Unsigned_64;
      Root  : Unsigned_64;
      P     : Buffer_Index;
   begin
      View :=
        (Version             => 0,
         Size_Of_Offsets     => 0,
         Size_Of_Lengths     => 0,
         Base_Address        => 0,
         End_Of_File_Address => 0,
         Root_Header_Address => 0);
      Error := Bad_Signature;

      if not Has_Signature (Buf (Pos .. Pos + Signature_Size - 1)) then
         return;
      end if;

      --  Signature (8) + version (1): Pos + 8 is inside the head chunk.
      V := Buf (Pos + Signature_Size);
      Error := Bad_Version;
      if not Valid_Version (V) then
         return;
      end if;

      if V = 0 then
         --  v0: sizes at +13/+14; then base, free-space, eof, driver,
         --  then the root-group *symbol table entry* (name, header,
         --  cache, reserved, scratch). The header address we need is
         --  the entry's second field.
         --  Layout: sig(8) ver(9) fssv(10) rsv(11) res(12) shv(13)
         --  so(14) sl(15) res(16) leafK(17..18) intK(19..20)
         --  flags(21..24) base(25..) free eof drv root-entry.
         S_Off := Natural (Buf (Pos + 13));
         S_Len := Natural (Buf (Pos + 14));
         if S_Off /= 2 and then S_Off /= 4 and then S_Off /= 8 then
            return;
         end if;
         if S_Len /= 2 and then S_Len /= 4 and then S_Len /= 8 then
            return;
         end if;
         --  First address starts at Pos + 24 (0-based 24 => +24).
         P := Pos + 24;
         Base := Get_Offset_LE (Buf, P, S_Off);
         --  Global free-space index address (always undefined in
         --  v0/v1 files; skipped).
         P := P + Buffer_Index (S_Off);
         P := P + Buffer_Index (S_Off);
         Eof := Get_Offset_LE (Buf, P, S_Off);
         P := P + Buffer_Index (S_Off);
         --  Driver information block address (skipped).
         P := P + Buffer_Index (S_Off);
         --  Root symbol table entry: skip the link-name offset, keep
         --  the object header address.
         P := P + Buffer_Index (S_Off);
         Root := Get_Offset_LE (Buf, P, S_Off);
      else
         --  v2/v3: ver(8) so(9) sl(10) flags(11) base(12..)
         --  then ext, eof, root. (0-based offsets from Pos.)
         S_Off := Natural (Buf (Pos + 9));
         S_Len := Natural (Buf (Pos + 10));
         if S_Off /= 2 and then S_Off /= 4 and then S_Off /= 8 then
            return;
         end if;
         if S_Len /= 2 and then S_Len /= 4 and then S_Len /= 8 then
            return;
         end if;
         P := Pos + 12;
         Base := Get_Offset_LE (Buf, P, S_Off);
         P := P + Buffer_Index (S_Off);
         --  Extension address (skipped).
         P := P + Buffer_Index (S_Off);
         Eof := Get_Offset_LE (Buf, P, S_Off);
         P := P + Buffer_Index (S_Off);
         Root := Get_Offset_LE (Buf, P, S_Off);
      end if;

      View :=
        (Version             => V,
         Size_Of_Offsets     => S_Off,
         Size_Of_Lengths     => S_Len,
         Base_Address        => Base,
         End_Of_File_Address => Eof,
         Root_Header_Address => Root);
      Error := None;
   end Parse;

end Hdf5_Spot.Superblock;
