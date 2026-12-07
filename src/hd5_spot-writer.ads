--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Writer, Phase 1: API shape only. Every entry point returns
--  Unsupported until ROADMAP v0.4.0 (write path). The shape is
--  published now so the C API stays stable once writing lands.

pragma SPARK_Mode (On);

with Hd5_Spot.Dataset; use Hd5_Spot.Dataset;

package Hd5_Spot.Writer is

   --  Target superblock version for files this library will write.
   Write_Version : constant Unsigned_8 := 2;

   --  Encode a version-2 superblock prefix into Buf (signature +
   --  fixed part). Phase 1: returns Unsupported.
   procedure Encode_Superblock
     (Buf   : in out Byte_Buffer;
      Last  : in out Natural;
      Error : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1);

   --  Append a contiguous LE dataset image after Last. Phase 1:
   --  returns Unsupported.
   procedure Append_Contiguous_Dataset
     (Buf   : in out Byte_Buffer;
      Last  : in out Natural;
      Rank  : Natural;
      Dims  : Dim_Array;
      Error : out Error_Kind)
   with
     Pre => Last <= Buf'Last
       and then (Buf'First = 1 or else Last >= Buf'First - 1)
       and then Rank in 1 .. Max_Dims;

end Hd5_Spot.Writer;
