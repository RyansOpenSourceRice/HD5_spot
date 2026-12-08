--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hd5_Spot.Dataset is

   --  Second half of Locate, split out so each verification condition
   --  stays small and the prover stays fast. The runtime guard in
   --  Locate discharges this precondition; everything below reasons
   --  only about these inputs.
   procedure Finish_Locate
     (Rank      : Natural;
      Dims      : Dim_Array;
      D_Class   : Unsigned_8;
      D_Size    : Natural;
      D_BE      : Boolean;
      Data_Addr : Unsigned_64;
      View      : out Dataset_View;
      Error     : out Error_Kind)
   with
     Pre => Rank in 1 .. Max_Dims
       and then D_Size /= 0
       and then (D_Class = Class_Fixed_Point
                 or else D_Class = Class_Floating)
   is
      Total    : Unsigned_64 := 1;
      Data_Len : Unsigned_64;
   begin
      View :=
        (Rank        => 0,
         Dims        => [others => 0],
         Total_Elems => 0,
         Datatype    =>
           (Class_Code => 16#FF#, Elem_Size => 1, Big_Endian => True),
         Data_Offset => 0,
         Data_Size   => 0);
      Error := Unsupported;

      if D_BE then
         return;
      end if;

      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Dims (D) = 0
           or else Total > Unsigned_64'Last / Dims (D)
         then
            return;
         end if;
         Total := Total * Dims (D);
      end loop;

      if Total > Unsigned_64'Last / Unsigned_64 (D_Size) then
         return;
      end if;
      Data_Len := Total * Unsigned_64 (D_Size);
      if Data_Len > Unsigned_64'Last - Data_Addr then
         Error := Bad_Offset;
         return;
      end if;

      View :=
        (Rank        => Rank,
         Dims        => Dims,
         Total_Elems => Total,
         Datatype    =>
           (Class_Code => D_Class, Elem_Size => D_Size,
            Big_Endian => False),
         Data_Offset => Data_Addr,
         Data_Size   => Data_Len);
      Error := None;
   end Finish_Locate;

   procedure Next_Segment
     (Cur     : in out Read_Cursor;
      Want    : Natural;
      Seg_Offset : out File_Offset;
      Len     : out Natural;
      Error   : out Error_Kind)
   is
      Take : Unsigned_64;
   begin
      Seg_Offset := 0;
      Len := 0;
      Error := Truncated;

      if Cur.Remaining = 0 then
         return;
      end if;

      --  Take = min (Remaining, Want); both sides fit in Natural here:
      --  Remaining can exceed Natural'Last only when the caller queued
      --  a multi-gibibyte range, so clamp through Unsigned_64 first.
      if Cur.Remaining <= Unsigned_64 (Want) then
         Take := Cur.Remaining;
      else
         Take := Unsigned_64 (Want);
      end if;

      --  Guard the offset advance against 64-bit wrap.
      if Take > Unsigned_64'Last - Cur.Next_At then
         Error := Bad_Offset;
         return;
      end if;

      Seg_Offset := Cur.Next_At;
      Len := Natural (Take);
      Cur.Next_At := Cur.Next_At + Take;
      Cur.Remaining := Cur.Remaining - Take;
      Error := None;
   end Next_Segment;

   procedure Locate
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      View    : out Dataset_View;
      Error   : out Error_Kind)
   is
      Msg_Count : Unsigned_16;
      Hdr_Size  : Unsigned_32;
      P         : Buffer_Index;
      M_Type    : Unsigned_16;
      M_Size    : Unsigned_16;
      Rank      : Natural := 0;
      Dims      : Dim_Array := [others => 0];
      Slots     : Natural;
      Need      : Natural;
      D_Class   : Unsigned_8 := 16#FF#;
      D_Size    : Natural := 0;
      D_BE      : Boolean := False;
      Have_Space : Boolean := False;
      Have_Type  : Boolean := False;
      Have_Data  : Boolean := False;
      Data_Addr : Unsigned_64 := 0;
   begin
      View :=
        (Rank        => 0,
         Dims        => [others => 0],
         Total_Elems => 0,
         Datatype    =>
           (Class_Code => 16#FF#, Elem_Size => 1, Big_Endian => True),
         Data_Offset => 0,
         Data_Size   => 0);
      Error := Bad_Version;

      --  Object header v1 prefix is 16 bytes: version(1)
      --  reserved(1) msg_count(2) refcount(4) header_size(4)
      --  reserved(4). Messages are 8-byte aligned; the stored size
      --  already includes body padding to a multiple of eight.
      if Buf (Hdr_Pos) /= 1 then
         return;
      end if;
      Msg_Count := Get_U16_LE (Buf, Hdr_Pos + 2);
      Hdr_Size := Get_U32_LE (Buf, Hdr_Pos + 8);
      pragma Unreferenced (Hdr_Size);

      Error := Unsupported;
      if Msg_Count = 0 or else Msg_Count > 64 then
         return;
      end if;

      P := Hdr_Pos + 16;
      for M in 1 .. 64 loop
         pragma Loop_Invariant (P >= Hdr_Pos + 16);
         pragma Loop_Invariant (P <= Hdr_Pos + 16 + 135 * (M - 1));
         exit when M > Natural (Msg_Count);
         --  Message header: type(2) size(2) flags(1) reserved(3).
         --  Two-stage bound: 8 bytes for the header, then the whole
         --  body must fit the chunk we were given. Every body read
         --  below stays inside P + 8 .. P + 8 + M_Size - 1.
         --  Written addition-first: no step can overflow because
         --  Buffer_Index leaves Max_Chunk_Size headroom.
         if P + 7 > Buf'Last then
            Error := Truncated;
            return;
         end if;
         M_Type := Get_U16_LE (Buf, P);
         M_Size := Get_U16_LE (Buf, P + 2);

         if M_Size > 120 then
            --  Message body must fit the header chunk we were given.
            Error := Truncated;
            return;
         end if;
         if P + 8 + Natural (M_Size) > Buf'Last + 1 then
            Error := Truncated;
            return;
         end if;

         if M_Type = Msg_Dataspace then
            --  v1: ver(1) ndims(1) flags(1) res(5) then S_Len-sized
            --  dims (all current, then all maxima). Permutation
            --  indices change element order: Unsupported.
            if M_Size >= 8 and then Buf (P + 8) = 1 then
               Rank := Natural (Buf (P + 9));
               if Rank in 1 .. Max_Dims
                 and then (Buf (P + 10) and 16#02#) = 0
               then
                  Slots :=
                    Rank * (if (Buf (P + 10) and 16#01#) /= 0 then 2
                            else 1);
                  Need := 8 + Slots * S_Len;
                  if Natural (M_Size) >= Need then
                     for D in 1 .. Max_Dims loop
                        exit when D > Rank;
                        declare
                           Off : constant Natural := 16 + (D - 1) * S_Len;
                           Q   : constant Buffer_Index :=
                             P + Buffer_Index (Off);
                        begin
                           Dims (D) :=
                             Get_Offset_LE (Buf, Q, S_Len);
                        end;
                     end loop;
                     Have_Space := True;
                  end if;
               end if;
            end if;
         elsif M_Type = Msg_Datatype then
            --  class+ver(1) bits(3) size(4): fixed(0)/float(1) only.
            --  Raw is range-checked before converting to Natural:
            --  a raw dimension size above Natural'Last must not raise.
            if M_Size >= 8 then
               D_Class := Buf (P + 8) and 16#0F#;
               declare
                  Raw : constant Unsigned_32 := Get_U32_LE (Buf, P + 12);
               begin
                  D_Size := (if Raw in 1 | 2 | 4 | 8 then Natural (Raw)
                             else 0);
               end;
               D_BE := (Buf (P + 9) and 16#01#) /= 0;
               if (D_Class = Class_Fixed_Point
                   or else D_Class = Class_Floating)
                 and then D_Size /= 0
               then
                  Have_Type := True;
               end if;
            end if;
         elsif M_Type = Msg_Data_Layout then
            --  v3/v4 contiguous: version(1), class(1), then the data
            --  address (offset-sized) and size (length-sized).
            --  class byte at body+1; address is the first offset.
            if Natural (M_Size) >= 2 + S_Off
              and then (Buf (P + 8) = 3 or else Buf (P + 8) = 4)
              and then Buf (P + 9) = Layout_Contiguous
            then
               Data_Addr := Get_Offset_LE (Buf, P + 10, S_Off);
               --  Contiguous size = product of dims * elem size,
               --  computed by the caller-visible view below.
               Have_Data := True;
            end if;
         elsif M_Type = Msg_Continuation then
            --  Phase 1 stores the whole header in one chunk.
            Error := Unsupported;
            return;
         end if;

         --  Advance past header(8) + body, 8-byte aligned.
         --  Adv in 8 .. 135; the Loop_Invariant above plus the
         --  Buf'Last bound keep P inside Buffer_Index.
         declare
            Adv : constant Integer :=
              8 + Integer (M_Size) + ((-(Integer (M_Size))) mod 8);
         begin
            P := P + Buffer_Index (Adv);
         end;
      end loop;

      if not (Have_Space and then Have_Type and then Have_Data) then
         Error := Unsupported;
         return;
      end if;

      --  Runtime re-validation: the walk above sets these only on
      --  matching messages, but the facts are loop-carried and the
      --  prover cannot follow them cheaply. Re-checking here is both
      --  honest defense and the discharge for every check below
      --  (divide-by-zero, conversions, view bounds).
      if Rank not in 1 .. Max_Dims
        or else D_Size = 0
        or else (D_Class /= Class_Fixed_Point
                 and then D_Class /= Class_Floating)
      then
         Error := Unsupported;
         return;
      end if;

      Finish_Locate
        (Rank, Dims, D_Class, D_Size, D_BE, Data_Addr, View, Error);
   end Locate;

end Hd5_Spot.Dataset;
