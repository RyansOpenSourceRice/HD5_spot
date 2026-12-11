--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Superblock parser (versions 0, 2, 3). Operates on a caller-supplied
--  chunk holding the first bytes of the file; the streaming backend
--  only ever reads the head chunk for this step.

pragma SPARK_Mode (On);

package Hdf5_Spot.Superblock is

   --  Minimum head chunk: signature + v0 fixed part with 8-byte
   --  offsets (8 + 48 = 56); v2/v3 need less. 512 covers all.
   Min_Head_Chunk : constant Positive := 512;

   type Superblock_View is record
      Version              : Unsigned_8;
      Size_Of_Offsets      : Natural;
      Size_Of_Lengths      : Natural;
      Base_Address         : File_Offset;
      End_Of_File_Address  : File_Offset;
      Root_Header_Address  : File_Offset;
   end record;

   function Valid_Version (V : Unsigned_8) return Boolean is
     (V = 0 or else V = 2 or else V = 3)
   with Inline;

   --  Parse the superblock at Pos. Needs at most the first 512 bytes
   --  of the file in Buf for 8-byte offsets (less for 2/4-byte).
   procedure Parse
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      View  : out Superblock_View;
      Error : out Error_Kind)
   with
     Pre => Pos >= Buf'First and then Pos + Min_Head_Chunk <= Buf'Last + 1;

end Hdf5_Spot.Superblock;
