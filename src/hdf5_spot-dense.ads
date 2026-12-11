--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Dense (fractal-heap) link and attribute storage traversal.
--  Streams records out of a version-2 B-tree and resolves each heap
--  ID to its object, so a group or attribute set is never materialised
--  in memory and never limited by a record-count cap. Name lookup
--  descends the B-tree by the Jenkins hash instead of scanning.
--
--  All parsing of the bytes is delegated to the SPARK units
--  Fractal_Heap and V2_Btree. This unit only performs file I/O and
--  bounded traversal, so SPARK_Mode is Off (same rationale as
--  Groups).

pragma SPARK_Mode (Off);

with Hdf5_Spot.Fractal_Heap;
with Hdf5_Spot.Stream_File;
with Hdf5_Spot.V2_Btree;

package Hdf5_Spot.Dense is

   --  Largest object prefix read for parsing. Attribute message
   --  headers, names, datatype/dataspace descriptions, and scalar
   --  values all fit; larger (huge) objects are still located, and
   --  their names parsed from this prefix.
   Max_Object_Prefix : constant Positive := 1_024;

   --  A managed direct block is at most 64 KiB in HDF5.
   Max_Block_Bytes : constant Positive := 65_536;

   type Link_Cursor is limited private;
   type Attr_Cursor is limited private;

   --  Open a dense group's link stream. Total is the exact number of
   --  links from the B-tree header. The cursor is read with
   --  Next_Link until Error = Not_Found.
   procedure Open_Links
     (H          : Hdf5_Spot.Stream_File.Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      C          : out Link_Cursor;
      Total      : out Unsigned_64;
      Error      : out Error_Kind);

   procedure Next_Link
     (H      : Hdf5_Spot.Stream_File.Handle;
      C      : in out Link_Cursor;
      Name   : out String;
      Len    : out Natural;
      Target : out File_Offset;
      Error  : out Error_Kind);
   --  End of stream is Not_Found; the caller stops there.

   --  Resolve one name through the type-5 name index. Soft/external
   --  links are Unsupported, a missing name is Not_Found.
   procedure Find_Link
     (H          : Hdf5_Spot.Stream_File.Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      Name       : String;
      Target     : out File_Offset;
      Error      : out Error_Kind);

   procedure Open_Attributes
     (H          : Hdf5_Spot.Stream_File.Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      C          : out Attr_Cursor;
      Total      : out Unsigned_64;
      Error      : out Error_Kind);

   procedure Next_Attribute
     (H    : Hdf5_Spot.Stream_File.Handle;
      C    : in out Attr_Cursor;
      Name : out String;
      Len  : out Natural;
      Error : out Error_Kind);

   --  Locate one attribute object by name. Obj holds the heap object
   --  prefix (min (object length, Obj'Length)); Found is False when
   --  the name is absent.
   procedure Find_Attribute
     (H          : Hdf5_Spot.Stream_File.Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      Name       : String;
      Obj        : out Byte_Buffer;
      Obj_Len    : out Natural;
      Found      : out Boolean;
      Error      : out Error_Kind);

private

   Max_Depth : constant Positive := Hdf5_Spot.V2_Btree.Max_Depth;
   Max_Stack : constant Positive := Max_Depth + 1;

   type Frame is record
      Addr        : File_Offset;
      Level       : Natural;
      NRec        : Natural;
      Pos         : Natural;
      Child_Done  : Boolean;
   end record;

   type Frame_Array is array (Positive range <>) of Frame;

   type Addr_Array is array (Positive range <>) of File_Offset;

   type Block_Cache is record
      Addrs : Addr_Array (1 .. 32);
      N     : Natural := 0;
   end record;

   type Common is record
      Heap      : Hdf5_Spot.Fractal_Heap.Header;
      Tree      : Hdf5_Spot.V2_Btree.Header;
      Layout    : Hdf5_Spot.V2_Btree.Layout;
      Heap_Addr : File_Offset;
      S_Off     : Natural;
      S_Len     : Natural;
      Stack     : Frame_Array (1 .. Max_Stack);
      Top       : Natural := 0;
      Done      : Boolean := True;
      Node      : Byte_Buffer (1 .. Buffer_Index (Hdf5_Spot.V2_Btree.Max_Node_Bytes));
      Node_At   : File_Offset := 0;
      Node_Valid : Boolean := False;
      Cache     : Block_Cache;
   end record;

   type Link_Cursor is limited record
      C : Common;
   end record;

   type Attr_Cursor is limited record
      C : Common;
   end record;

end Hdf5_Spot.Dense;
