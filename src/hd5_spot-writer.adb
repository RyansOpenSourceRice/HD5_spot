--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hd5_Spot.Writer is

   procedure Encode_Superblock
     (Buf   : in out Byte_Buffer;
      Last  : in out Natural;
      Error : out Error_Kind)
   is
      pragma Unreferenced (Buf, Last);
   begin
      Error := Unsupported;
   end Encode_Superblock;

   procedure Append_Contiguous_Dataset
     (Buf   : in out Byte_Buffer;
      Last  : in out Natural;
      Rank  : Natural;
      Dims  : Dim_Array;
      Error : out Error_Kind)
   is
      pragma Unreferenced (Buf, Last, Rank, Dims);
   begin
      Error := Unsupported;
   end Append_Contiguous_Dataset;

end Hd5_Spot.Writer;
