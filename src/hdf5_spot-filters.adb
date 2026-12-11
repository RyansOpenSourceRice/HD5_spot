--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Interfaces.C; use Interfaces.C;
with System;

package body Hdf5_Spot.Filters is

   function C_Inflate
     (In_Addr  : System.Address;
      In_Len   : unsigned_long;
      Out_Addr : System.Address;
      Out_Len  : access unsigned_long) return int
   with
     Import, Convention => C, External_Name => "hdf5_inflate";

   procedure C_Unshuffle
     (In_Addr   : System.Address;
      Out_Addr  : System.Address;
      Nbytes    : unsigned_long;
      Elem_Size : unsigned)
   with
     Import, Convention => C, External_Name => "hdf5_unshuffle";

   procedure C_Shuffle
     (In_Addr   : System.Address;
      Out_Addr  : System.Address;
      Nbytes    : unsigned_long;
      Elem_Size : unsigned)
   with
     Import, Convention => C, External_Name => "hdf5_shuffle";

   function C_Deflate
     (In_Addr  : System.Address;
      In_Len   : unsigned_long;
      Out_Addr : System.Address;
      Out_Cap  : unsigned_long;
      Out_Len  : access unsigned_long;
      Level    : int) return int
   with
     Import, Convention => C, External_Name => "hdf5_deflate";

   procedure Inflate
     (Stored      : Byte_Buffer;
      Stored_Len  : Natural;
      Logical     : out Byte_Buffer;
      Logical_Len : Natural;
      Error       : out Error_Kind)
   is
      Out_Len : aliased unsigned_long;
      Rc      : int;
   begin
      for I in Logical'Range loop
         Logical (I) := 0;
      end loop;
      Error := Bad_Layout;
      if Stored_Len = 0 or else Logical_Len = 0 then
         return;
      end if;
      if Stored_Len > Max_Stored_Chunk
        or else Logical_Len > Max_Read_Chunk
      then
         Error := Unsupported;
         return;
      end if;
      if Stored_Len > Stored'Length or else Logical_Len > Logical'Length then
         return;
      end if;
      if Stored'First + Buffer_Index (Stored_Len) - 1 > Stored'Last then
         return;
      end if;
      if Logical'First + Buffer_Index (Logical_Len) - 1 > Logical'Last then
         return;
      end if;
      Out_Len := unsigned_long (Logical_Len);
      Rc := C_Inflate
        (Stored (Stored'First)'Address,
         unsigned_long (Stored_Len),
         Logical (Logical'First)'Address,
         Out_Len'Access);
      if Rc /= 0 or else Out_Len /= unsigned_long (Logical_Len) then
         Error := Io_Error;
         return;
      end if;
      Error := None;
   end Inflate;

   procedure Unshuffle
     (Shuffled     : Byte_Buffer;
      Shuffled_Len : Natural;
      Logical      : out Byte_Buffer;
      Logical_Len  : Natural;
      Elem_Size    : Positive;
      Error        : out Error_Kind)
   is
   begin
      for I in Logical'Range loop
         Logical (I) := 0;
      end loop;
      Error := Bad_Layout;
      if Elem_Size not in 1 | 2 | 4 | 8 then
         Error := Unsupported;
         return;
      end if;
      if Shuffled_Len = 0 or else Logical_Len = 0 then
         return;
      end if;
      if Shuffled_Len /= Logical_Len then
         return;
      end if;
      if Shuffled_Len > Max_Read_Chunk or else Logical_Len > Max_Read_Chunk then
         Error := Unsupported;
         return;
      end if;
      if Shuffled_Len > Shuffled'Length or else Logical_Len > Logical'Length then
         return;
      end if;
      if Shuffled_Len mod Elem_Size /= 0 then
         return;
      end if;
      C_Unshuffle
        (Shuffled (Shuffled'First)'Address,
         Logical (Logical'First)'Address,
         unsigned_long (Shuffled_Len),
         unsigned (Elem_Size));
      Error := None;
   end Unshuffle;

   procedure Decompress_Chunk
     (Stored      : Byte_Buffer;
      Stored_Len  : Natural;
      Logical     : out Byte_Buffer;
      Logical_Len : Natural;
      Has_Shuffle : Boolean;
      Has_Deflate : Boolean;
      Elem_Size   : Positive;
      Error       : out Error_Kind)
   is
      Temp : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk)) :=
        [others => 0];
      E : Error_Kind := Unsupported;
   begin
      for I in Logical'Range loop
         Logical (I) := 0;
      end loop;
      Error := Unsupported;
      if not Has_Shuffle and then not Has_Deflate then
         return;
      end if;
      if Elem_Size not in 1 | 2 | 4 | 8 then
         return;
      end if;
      if Stored_Len = 0 or else Logical_Len = 0 then
         Error := Bad_Layout;
         return;
      end if;
      if Stored_Len > Max_Stored_Chunk
        or else Logical_Len > Max_Read_Chunk
      then
         return;
      end if;
      if Has_Shuffle and then not Has_Deflate then
         Unshuffle (Stored, Stored_Len, Logical, Logical_Len, Elem_Size, E);
         Error := E;
         return;
      end if;
      if Has_Deflate and then not Has_Shuffle then
         Inflate (Stored, Stored_Len, Logical, Logical_Len, E);
         Error := E;
         return;
      end if;
      --  Shuffle + deflate: inflate into Temp, then unshuffle to Logical.
      if Logical_Len > Temp'Length then
         return;
      end if;
      Inflate (Stored, Stored_Len, Temp, Logical_Len, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Unshuffle (Temp, Logical_Len, Logical, Logical_Len, Elem_Size, E);
      Error := E;
   end Decompress_Chunk;

   procedure Compress_Chunk
     (Logical     : Byte_Buffer;
      Logical_Len : Natural;
      Stored      : out Byte_Buffer;
      Stored_Len  : out Natural;
      Has_Shuffle : Boolean;
      Has_Deflate : Boolean;
      Elem_Size   : Positive;
      Level       : Natural;
      Error       : out Error_Kind)
   is
      Temp : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk)) :=
        [others => 0];
      Out_Len : aliased unsigned_long;
      Rc      : int;
   begin
      for I in Stored'Range loop
         Stored (I) := 0;
      end loop;
      Stored_Len := 0;
      Error := Unsupported;
      if not Has_Shuffle and then not Has_Deflate then
         return;
      end if;
      if Elem_Size not in 1 | 2 | 4 | 8 or else Level > 9 then
         return;
      end if;
      if Logical_Len = 0 or else Logical_Len > Max_Read_Chunk then
         Error := Bad_Layout;
         return;
      end if;
      if Logical_Len > Logical'Length then
         return;
      end if;
      if Logical'First + Buffer_Index (Logical_Len) - 1 > Logical'Last then
         return;
      end if;
      if Has_Shuffle and then Logical_Len mod Elem_Size /= 0 then
         Error := Bad_Layout;
         return;
      end if;

      if not Has_Deflate then
         --  Shuffle only: stored size equals the logical size.
         if Logical_Len > Stored'Length then
            return;
         end if;
         if Stored'First + Buffer_Index (Logical_Len) - 1 > Stored'Last then
            return;
         end if;
         C_Shuffle
           (Logical (Logical'First)'Address,
            Stored (Stored'First)'Address,
            unsigned_long (Logical_Len),
            unsigned (Elem_Size));
         Stored_Len := Logical_Len;
         Error := None;
         return;
      end if;

      --  Deflate alone consumes the logical bytes; shuffle + deflate
      --  transposes into Temp first (shuffle precedes deflate in the
      --  pipeline message, so the reverse order is correct here).
      if Has_Shuffle then
         if Logical_Len > Temp'Length then
            return;
         end if;
         C_Shuffle
           (Logical (Logical'First)'Address,
            Temp (Temp'First)'Address,
            unsigned_long (Logical_Len),
            unsigned (Elem_Size));
         Out_Len := unsigned_long (Stored'Length);
         Rc := C_Deflate
           (Temp (Temp'First)'Address,
            unsigned_long (Logical_Len),
            Stored (Stored'First)'Address,
            unsigned_long (Stored'Length),
            Out_Len'Access,
            int (Level));
      else
         Out_Len := unsigned_long (Stored'Length);
         Rc := C_Deflate
           (Logical (Logical'First)'Address,
            unsigned_long (Logical_Len),
            Stored (Stored'First)'Address,
            unsigned_long (Stored'Length),
            Out_Len'Access,
            int (Level));
      end if;
      if Rc /= 0 or else Out_Len = 0
        or else Out_Len > unsigned_long (Stored'Length)
        or else Out_Len > unsigned_long (Max_Stored_Chunk)
      then
         Error := Io_Error;
         return;
      end if;
      Stored_Len := Natural (Out_Len);
      Error := None;
   end Compress_Chunk;

end Hdf5_Spot.Filters;
