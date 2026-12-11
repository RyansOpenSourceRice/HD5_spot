--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Root bodies: little-endian encoders and the Jenkins lookup3 hash
--  (hashlittle, initval 0) used for version-2 superblock checksums.
--  All arithmetic is modular (Unsigned_32 wraps) or range-checked, so
--  Silver holds for every caller buffer.

pragma SPARK_Mode (On);

package body Hdf5_Spot is

   procedure Put_U16_LE
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_16)
   is
   begin
      Buf (Pos) := Unsigned_8 (V and 16#FF#);
      Buf (Pos + 1) := Unsigned_8 (Shift_Right (V, 8) and 16#FF#);
   end Put_U16_LE;

   procedure Put_U32_LE
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_32)
   is
   begin
      Put_U16_LE (Buf, Pos, Unsigned_16 (V and 16#FFFF#));
      Put_U16_LE (Buf, Pos + 2, Unsigned_16 (Shift_Right (V, 16)));
   end Put_U32_LE;

   procedure Put_U64_LE
     (Buf : in out Byte_Buffer; Pos : Buffer_Index; V : Unsigned_64)
   is
   begin
      Put_U32_LE (Buf, Pos, Unsigned_32 (V and 16#FFFF_FFFF#));
      Put_U32_LE
        (Buf, Pos + 4, Unsigned_32 (Shift_Right (V, 32) and 16#FFFF_FFFF#));
   end Put_U64_LE;

   procedure Put_Offset_LE
     (Buf  : in out Byte_Buffer;
      Pos  : Buffer_Index;
      V    : Unsigned_64;
      Size : Natural)
   is
   begin
      case Size is
         when 2 =>
            Put_U16_LE (Buf, Pos, Unsigned_16 (V and 16#FFFF#));
         when 4 =>
            Put_U32_LE (Buf, Pos, Unsigned_32 (V and 16#FFFF_FFFF#));
         when 8 =>
            Put_U64_LE (Buf, Pos, V);
         when others =>
            null;
      end case;
   end Put_Offset_LE;

   function Jenkins_Lookup3 (Buf : Byte_Buffer) return Unsigned_32 is

      procedure Mix (A, B, C : in out Unsigned_32) is
      begin
         A := A - C;
         A := A xor Rotate_Left (C, 4);
         C := C + B;
         B := B - A;
         B := B xor Rotate_Left (A, 6);
         A := A + C;
         C := C - B;
         C := C xor Rotate_Left (B, 8);
         B := B + A;
         A := A - C;
         A := A xor Rotate_Left (C, 16);
         C := C + B;
         B := B - A;
         B := B xor Rotate_Left (A, 19);
         A := A + C;
         C := C - B;
         C := C xor Rotate_Left (B, 4);
         B := B + A;
      end Mix;

      procedure Final (A, B, C : in out Unsigned_32) is
      begin
         C := C xor B;
         C := C - Rotate_Left (B, 14);
         A := A xor C;
         A := A - Rotate_Left (C, 11);
         B := B xor A;
         B := B - Rotate_Left (A, 25);
         C := C xor B;
         C := C - Rotate_Left (B, 16);
         A := A xor C;
         A := A - Rotate_Left (C, 4);
         B := B xor A;
         B := B - Rotate_Left (A, 14);
         C := C xor B;
         C := C - Rotate_Left (B, 24);
      end Final;

      A     : Unsigned_32 :=
        16#DEAD_BEEF# + Unsigned_32 (Buf'Length);
      B     : Unsigned_32 := A;
      C     : Unsigned_32 := A;
      Full  : Natural := Buf'Length / 12;
      Tail  : Natural := Buf'Length - Full * 12;
      P     : Buffer_Index := Buf'First;
      T0    : Unsigned_8 := 0;
      T1    : Unsigned_8 := 0;
      T2    : Unsigned_8 := 0;
      T3    : Unsigned_8 := 0;
      T4    : Unsigned_8 := 0;
      T5    : Unsigned_8 := 0;
      T6    : Unsigned_8 := 0;
      T7    : Unsigned_8 := 0;
      T8    : Unsigned_8 := 0;
      T9    : Unsigned_8 := 0;
      T10   : Unsigned_8 := 0;
      T11   : Unsigned_8 := 0;
   begin
      --  Reference lookup3 loops while the remaining length is greater
      --  than 12, then folds the final 1..12 bytes through the tail
      --  switch. A length that is an exact multiple of 12 therefore
      --  keeps its last block for the tail (with final) instead of
      --  mixing it and finalizing with a zero tail. Version-2 object
      --  header chunks hit this case (a real 6,276-byte OCHK block
      --  was the pinned vector).
      if Tail = 0 and then Full > 0 then
         Full := Full - 1;
         Tail := 12;
      end if;
      pragma Assert (Full * 12 <= Buf'Length);
      for K in 1 .. Full loop
         pragma Loop_Invariant (P = Buf'First + (K - 1) * 12);
         pragma Loop_Invariant (P + 11 <= Buf'Last + 1);
         A := A + Get_U32_LE (Buf, P);
         B := B + Get_U32_LE (Buf, P + 4);
         C := C + Get_U32_LE (Buf, P + 8);
         Mix (A, B, C);
         P := P + 12;
      end loop;
      pragma Assert (P = Buf'First + Full * 12);
      --  Tail cascade: each present byte folds in, like the C
      --  switch fall-through of the reference hashlittle. P now
      --  marks the first tail byte, inside the chunk by the assert
      --  above plus the Tail guards below.
      if Tail >= 1 then
         T0 := Buf (P);
      end if;
      if Tail >= 2 then
         T1 := Buf (P + 1);
      end if;
      if Tail >= 3 then
         T2 := Buf (P + 2);
      end if;
      if Tail >= 4 then
         T3 := Buf (P + 3);
      end if;
      if Tail >= 5 then
         T4 := Buf (P + 4);
      end if;
      if Tail >= 6 then
         T5 := Buf (P + 5);
      end if;
      if Tail >= 7 then
         T6 := Buf (P + 6);
      end if;
      if Tail >= 8 then
         T7 := Buf (P + 7);
      end if;
      if Tail >= 9 then
         T8 := Buf (P + 8);
      end if;
      if Tail >= 10 then
         T9 := Buf (P + 9);
      end if;
      if Tail >= 11 then
         T10 := Buf (P + 10);
      end if;
      if Tail >= 12 then
         T11 := Buf (P + 11);
      end if;
      A := A
        + Shift_Left (Unsigned_32 (T3), 24)
        + Shift_Left (Unsigned_32 (T2), 16)
        + Shift_Left (Unsigned_32 (T1), 8)
        + Unsigned_32 (T0);
      B := B
        + Shift_Left (Unsigned_32 (T7), 24)
        + Shift_Left (Unsigned_32 (T6), 16)
        + Shift_Left (Unsigned_32 (T5), 8)
        + Unsigned_32 (T4);
      C := C
        + Shift_Left (Unsigned_32 (T11), 24)
        + Shift_Left (Unsigned_32 (T10), 16)
        + Shift_Left (Unsigned_32 (T9), 8)
        + Unsigned_32 (T8);
      Final (A, B, C);
      return C;
   end Jenkins_Lookup3;

end Hdf5_Spot;
