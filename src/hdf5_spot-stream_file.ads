--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Streaming file backend. Thin, non-SPARK shim over Ada.Streams.Stream_IO:
--  opens a file once, then serves fixed-size Read_At slices at absolute
--  64-bit offsets. The caller owns every buffer; this unit never
--  allocates, never loads a whole file. SPARK_Mode is Off here because
--  Stream_IO is outside the SPARK subset; all parsing of the bytes
--  stays in the SPARK units. Rationale recorded in DESIGN.md.

pragma SPARK_Mode (Off);

package Hdf5_Spot.Stream_File is

   subtype Handle is Positive range 1 .. Max_Open_Files;

   --  Open for streaming reads. Returns Bad_Handle only when the
   --  table is full (Too_Many_Open); OS failures map to Io_Error.
   procedure Open_Read
     (Path   : String;
      H      : out Handle;
      Error  : out Error_Kind);

   --  Create (or truncate) for streaming writes. Same error rules
   --  as Open_Read. A created file reads back through Open_Read;
   --  there is no append mode in v0.5.0.
   procedure Create_Write
     (Path   : String;
      H      : out Handle;
      Error  : out Error_Kind);

   procedure Close (H : Handle);

   function Is_Open (H : Handle) return Boolean;

   --  Read exactly Buf'Length bytes at absolute Offset into Buf.
   --  Short reads at end-of-file are Io_Error (callers size reads
   --  from parsed metadata, so short reads are always corruption).
   procedure Read_At
     (H      : Handle;
      Offset : File_Offset;
      Buf    : out Byte_Buffer;
      Error  : out Error_Kind);

   --  Write exactly Buf'Length bytes at absolute Offset from Buf.
   --  Short writes extend the file; OS failures are Io_Error. Empty
   --  buffers are Bad_Offset (callers size writes from planned
   --  metadata, so empties are always caller bugs).
   procedure Write_At
     (H      : Handle;
      Offset : File_Offset;
      Buf    : Byte_Buffer;
      Error  : out Error_Kind);

   --  File size in bytes (for pre-sizing streaming plans).
   procedure File_Size
     (H     : Handle;
      Bytes : out File_Offset;
      Error : out Error_Kind);

end Hdf5_Spot.Stream_File;
