--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hdf5_Spot.V1_Chunk_Tree is

   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
        when 2 => 16#FFFF#,
        when 4 => 16#FFFF_FFFF#,
        when others => Unsigned_64'Last)
   with Inline;

   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      Hdr   : out Header;
      Error : out Error_Kind)
   is
      Left_At  : constant Buffer_Index := Pos + 8;
      Right_At : constant Buffer_Index := Pos + 8 + Buffer_Index (S_Off);
   begin
      Hdr := (Level => 0, Used => 0, Left => 0, Right => 0);
      Error := Bad_Signature;

      if Buf (Pos .. Pos + 3) /=
        [Character'Pos ('T'), Character'Pos ('R'),
         Character'Pos ('E'), Character'Pos ('E')]
      then
         return;
      end if;
      Error := Bad_Layout;
      if Buf (Pos + 4) /= 1 then
         return;
      end if;
      Hdr.Level := Natural (Buf (Pos + 5));
      Hdr.Used := Natural (Get_U16_LE (Buf, Pos + 6));
      Hdr.Left := Get_Offset_LE (Buf, Left_At, S_Off);
      Hdr.Right := Get_Offset_LE (Buf, Right_At, S_Off);
      if Hdr.Level > Max_Depth then
         Error := Unsupported;
         return;
      end if;
      --  A node must hold at least the terminator key inside the
      --  fixed read bound; Entry checks the exact node bytes.
      if Hdr.Used > (Max_Node_Bytes - 24) / 8 then
         Error := Unsupported;
         return;
      end if;
      Error := None;
   end Parse_Header;

   procedure Decode_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Rank     : Natural;
      Index    : Natural;
      Hdr      : Header;
      Raw      : out Dataset.Chunk_Raw;
      Origin   : out Dataset.Dim_Array;
      Reserved_Last : out Unsigned_64;
      Error    : out Error_Kind)
   is
      Key   : constant Natural := Key_Bytes (Rank);
      Ent_At : constant Buffer_Index :=
        Buffer_Index (Pos + 24 + Index * Entry_Bytes (Rank, S_Off));
      Size  : constant Unsigned_32 := Get_U32_LE (Buf, Ent_At);
      Mask  : constant Unsigned_32 := Get_U32_LE (Buf, Ent_At + 4);
      Child : Unsigned_64;
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Origin := [others => 0];
      Reserved_Last := 0;
      Error := Bad_Layout;
      if Index >= Hdr.Used then
         return;
      end if;

      for D in 1 .. Dataset.Max_Dims loop
         exit when D > Rank;
         Origin (D) := Get_U64_LE (Buf, Buffer_Index (Ent_At + 8 + (D - 1) * 8));
      end loop;
      Reserved_Last := Get_U64_LE (Buf, Buffer_Index (Ent_At + 8 + Rank * 8));
      Child := Get_Offset_LE (Buf, Buffer_Index (Ent_At + Key), S_Off);
      Raw.Stored_Size := Unsigned_64 (Size);
      Raw.Filter_Mask := Mask;
      if Child = Undefined_Offset (S_Off) then
         Error := None;
         return;
      end if;
      Raw.Addr := Child;
      Raw.Defined := True;
      Error := None;
   end Decode_Entry;

   function Terminator_Size
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      Rank  : Natural;
      Hdr   : Header) return Unsigned_32
   is
      T_At : constant Buffer_Index :=
        Buffer_Index (Pos + 24 + Hdr.Used * Entry_Bytes (Rank, S_Off));
   begin
      return Get_U32_LE (Buf, T_At);
   end Terminator_Size;

end Hdf5_Spot.V1_Chunk_Tree;
