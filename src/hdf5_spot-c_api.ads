--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  C-callable API for Hdf5_Spot. SPARK_Mode is Off at this boundary:
--  C pointers, exceptions from the OS, and process-global error text
--  are outside the SPARK subset. All parsing stays in the SPARK units;
--  this package only marshals. No Ada exception ever crosses into C:
--  every wrapper catches all exceptions and returns an error code.
--  Rationale recorded in DESIGN.md.

pragma SPARK_Mode (Off);

with Interfaces.C; use Interfaces.C;
with Interfaces.C.Strings;
with System;

package Hdf5_Spot.C_API is

   HDF5_OK          : constant int := 0;
   HDF5_TRUNCATED   : constant int := 1;
   HDF5_BAD_SIG     : constant int := 2;
   HDF5_BAD_VERSION : constant int := 3;
   HDF5_BAD_OFFSET  : constant int := 4;
   HDF5_BAD_SUM     : constant int := 5;
   HDF5_BAD_LAYOUT  : constant int := 6;
   HDF5_UNSUPPORTED : constant int := 7;
   HDF5_NO_SPACE    : constant int := 8;
   HDF5_IO_ERROR    : constant int := 9;
   HDF5_NOT_OPEN    : constant int := 10;
   HDF5_BAD_HANDLE  : constant int := 11;
   HDF5_TOO_MANY    : constant int := 12;
   HDF5_NOT_FOUND   : constant int := 13;

   function To_C_Error (E : Error_Kind) return int;

   --  Open a file for streaming reads. On success *H_Out holds a
   --  handle for the other calls. Path is NUL-terminated UTF-8.
   function Hdf5_Open
     (Path  : Interfaces.C.Strings.chars_ptr;
      H_Out : access int) return int;
   pragma Export (C, Hdf5_Open, "hdf5_open");

   function Hdf5_Close (H : int) return int;
   pragma Export (C, Hdf5_Close, "hdf5_close");

   --  Read Len bytes at absolute Offset into Buf. Short reads and
   --  zero lengths are errors; size reads from parsed metadata.
   function Hdf5_Read_At
     (H      : int;
      Offset : unsigned_long_long;
      Buf    : System.Address;
      Len    : size_t) return int;
   pragma Export (C, Hdf5_Read_At, "hdf5_read_at");

   --  Parse the superblock: version, end-of-file address,
   --  root-group object-header address. Null out-pointers rejected.
   function Hdf5_Superblock
     (H       : int;
      Version : access unsigned_char;
      Eof_At  : access unsigned_long_long;
      Root_At : access unsigned_long_long) return int;
   pragma Export (C, Hdf5_Superblock, "hdf5_superblock");

   --  Human-readable text for the last error on this thread's calls.
   --  Valid until the next Hdf5_* call; never NULL.
   function Hdf5_Last_Error return Interfaces.C.Strings.chars_ptr;
   pragma Export (C, Hdf5_Last_Error, "hdf5_last_error");

   --  List a group's links: NUL-separated names in Buf, *Count names.
   --  HDF5_NO_SPACE when Cap is short (Count still reports the total).
   function Hdf5_List_Names
     (H     : int;
      Path  : Interfaces.C.Strings.chars_ptr;
      Buf   : System.Address;
      Cap   : size_t;
      Count : access int) return int;
   pragma Export (C, Hdf5_List_Names, "hdf5_list_names");

   --  List an object's attribute names: NUL-separated names in Buf,
   --  *Count names. Obj_Path like "/a/b" ("" and "/" mean the root);
   --  missing objects are HDF5_NOT_FOUND. Same NO_SPACE rule as above.
   function Hdf5_List_Attrs
     (H        : int;
      Obj_Path : Interfaces.C.Strings.chars_ptr;
      Buf      : System.Address;
      Cap      : size_t;
      Count    : access int) return int;
   pragma Export (C, Hdf5_List_Attrs, "hdf5_list_attrs");

   --  Size in bytes of one attribute value (*Size). Scalar values
   --  only; present-but-unreadable data is HDF5_UNSUPPORTED.
   function Hdf5_Attr_Size
     (H        : int;
      Obj_Path : Interfaces.C.Strings.chars_ptr;
      Name     : Interfaces.C.Strings.chars_ptr;
      Size     : access unsigned_long_long) return int;
   pragma Export (C, Hdf5_Attr_Size, "hdf5_attr_size");

   --  Copy one attribute value into Buf. Len must equal the size
   --  from hdf5_attr_size exactly; anything else is HDF5_NO_SPACE.
   function Hdf5_Read_Attr
     (H        : int;
      Obj_Path : Interfaces.C.Strings.chars_ptr;
      Name     : Interfaces.C.Strings.chars_ptr;
      Buf      : System.Address;
      Len      : size_t) return int;
   pragma Export (C, Hdf5_Read_Attr, "hdf5_read_attr");

   --  Multi-object write: one C struct per dataset (path, rank,
   --  dims[8], dtype class/size, data/len). File-level equivalent
   --  of H5Fcreate + H5Gcreate + H5Dcreate/H5Dwrite for contiguous
   --  LE integer/float datasets with nested groups (single-shot;
   --  values stream per dataset, each at most 1 MiB).
   type C_Dims_Array is
     array (0 .. 7) of aliased unsigned_long_long;
   pragma Convention (C, C_Dims_Array);

   --  Layout mirrors struct hdf5_dataset_spec. Chunk_Rank is 0 for a
   --  contiguous dataset; otherwise it equals Rank and Chunk_Dims
   --  holds one dividing chunk size per dimension.
   type C_Dataset_In is record
      Path        : Interfaces.C.Strings.chars_ptr;
      Rank        : int;
      Dims        : C_Dims_Array;
      Dtype_Class : int;
      Dtype_Size  : int;
      Data        : System.Address;
      Len         : unsigned_long_long;
      Chunk_Rank  : int;
      Chunk_Dims  : C_Dims_Array;
      Chunk_Filter : int;
      Chunk_Level  : int;
   end record;
   pragma Convention (C, C_Dataset_In);

   function Hdf5_Write_Multi_File
     (File     : Interfaces.C.Strings.chars_ptr;
      Groups   : System.Address;
      Ngroups  : size_t;
      Datasets : System.Address;
      Ndatasets : size_t) return int;
   pragma Export (C, Hdf5_Write_Multi_File, "hdf5_write_multi_file");

   --  One scalar attribute for hdf5_write_multi_file_attrs. Target
   --  names the object: "" is the root, otherwise a group or dataset
   --  path. Value points at dtype_size little-endian bytes.
   type C_Attr_In is record
      Target      : Interfaces.C.Strings.chars_ptr;
      Name        : Interfaces.C.Strings.chars_ptr;
      Dtype_Class : int;
      Dtype_Size  : int;
      Value       : System.Address;
   end record;
   pragma Convention (C, C_Attr_In);

   function Hdf5_Write_Multi_File_Attrs
     (File      : Interfaces.C.Strings.chars_ptr;
      Groups    : System.Address;
      Ngroups   : size_t;
      Datasets  : System.Address;
      Ndatasets : size_t;
      Attrs     : System.Address;
      Nattrs    : size_t) return int;
   pragma Export
     (C, Hdf5_Write_Multi_File_Attrs, "hdf5_write_multi_file_attrs");

   --  Create a new file with one contiguous dataset: v2 superblock,
   --  root group with one link (Name, no slashes), then Len value
   --  bytes streamed from Data. Dims holds Rank current sizes;
   --  Dtype_Class is 0 (signed int), 1 (float), 2 (unsigned int) and
   --  Dtype_Size the element size (int 1/2/4/8, float 4/8). Len must
   --  equal the exact product; values above 1 MiB report
   --  HDF5_NO_SPACE (streaming writes are future work). Existing
   --  files are truncated; partial files may remain on Io_Error.
   function Hdf5_Write_Dataset_File
     (Path        : Interfaces.C.Strings.chars_ptr;
      Name        : Interfaces.C.Strings.chars_ptr;
      Rank        : int;
      Dims        : access unsigned_long_long;
      Dtype_Class : int;
      Dtype_Size  : int;
      Data        : System.Address;
      Len         : unsigned_long_long) return int;
   pragma Export (C, Hdf5_Write_Dataset_File, "hdf5_write_dataset_file");

end Hdf5_Spot.C_API;
