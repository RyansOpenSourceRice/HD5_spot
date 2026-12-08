--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Old-style group symbols, Phase 1: symbol-table message (0x0011),
--  version-1 B-tree nodes (group type), SNOD symbol-table nodes, and
--  local-heap headers plus NUL-terminated name extraction.
--  Single-group scope caps keep every parse inside caller chunks:
--  more than Max_Links entries anywhere is Unsupported, never a
--  misread. Layouts per the HDF5 File Format Specification
--  (see DESIGN.md References).

pragma SPARK_Mode (On);

package Hd5_Spot.Symbol is

   Max_Links      : constant Positive := 256;
   Max_Name_Len   : constant Positive := 256;
   Header_Chunk   : constant Positive := 4096;
   Max_Tree_Nodes : constant Positive := 64;
   Max_Tree_Depth : constant Positive := 8;

   Msg_Symbol_Table : constant Unsigned_16 := 16#0011#;

   Group_Btree_Type : constant Unsigned_8 := 0;
   Snod_Version     : constant Unsigned_8 := 1;
   Heap_Version     : constant Unsigned_8 := 0;

   Btree_Signature : constant Byte_Buffer (1 .. 4) := [84, 82, 69, 69];
   Snod_Signature  : constant Byte_Buffer (1 .. 4) := [83, 78, 79, 68];
   Heap_Signature  : constant Byte_Buffer (1 .. 4) := [72, 69, 65, 80];

   type Symbol_Table is record
      Btree_Addr : File_Offset;
      Heap_Addr  : File_Offset;
   end record;

   --  Walk a version-1 object header chunk for the symbol-table
   --  message. The chunk should span the whole header block
   --  (16-byte prefix + header_size bytes); the walk itself stops
   --  with Truncated if the message is not fully inside.
   procedure Parse_Header
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      Table   : out Symbol_Table;
      Error   : out Error_Kind)
   with
     Pre => Hdr_Pos >= Buf'First
       and then Hdr_Pos + 23 <= Buf'Last + 1
       and then S_Off in 2 | 4 | 8
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   type Btree_Head is record
      Node_Type    : Unsigned_8;
      Level        : Unsigned_8;
      Entries_Used : Natural;
   end record;

   --  Parse the 8 head bytes. Only group B-trees (type 0) are
   --  accepted; more than Max_Links entries is Unsupported.
   procedure Parse_Btree_Head
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      Head     : out Btree_Head;
      Error    : out Error_Kind)
   with
     Pre => Node_Pos >= Buf'First
       and then Node_Pos + 7 <= Buf'Last;

   --  Full node bytes for Used entries (head + siblings + keys +
   --  children + trailing key). Fits any caller chunk above 5 KiB.
   function Btree_Node_Bytes
     (Used  : Natural;
      S_Off : Natural;
      S_Len : Natural) return Natural is
     (8 + 2 * S_Off + (Used + 1) * S_Len + Used * S_Off)
   with
     Pre => Used <= Max_Links
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8;

   --  Entry I (0-based) of Used: heap offset of the key name and the
   --  child object address. Node chunk must hold the whole node.
   procedure Btree_Entry
     (Buf        : Byte_Buffer;
      Node_Pos   : Buffer_Index;
      I          : Natural;
      Used       : Natural;
      S_Off      : Natural;
      S_Len      : Natural;
      Key_Off    : out Unsigned_64;
      Child_Addr : out File_Offset;
      Error      : out Error_Kind)
   with
     Pre => Used in 1 .. Max_Links
       and then I < Used
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Node_Pos >= Buf'First
       and then Node_Pos + Btree_Node_Bytes (Used, S_Off, S_Len)
         <= Buf'Last + 1;

   --  SNOD head: signature, version 1, symbol count. Needs the
   --  8 head bytes addressable.
   procedure Parse_Snod_Head
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      Count    : out Natural;
      Error    : out Error_Kind)
   with
     Pre => Node_Pos >= Buf'First
       and then Node_Pos + 7 <= Buf'Last;

   --  One entry stride; full node bytes for Count entries.
   function Snod_Entry_Bytes (S_Off : Natural) return Natural is
     (2 * S_Off + 24)
   with Pre => S_Off in 2 | 4 | 8;

   function Snod_Node_Bytes
     (Count : Natural; S_Off : Natural) return Natural is
     (8 + Count * Snod_Entry_Bytes (S_Off))
   with
     Pre => Count <= Max_Links and then S_Off in 2 | 4 | 8;

   --  Entry I (0-based): heap offset of the link name, object header
   --  address, and cache type (0 none, 1 group, 2 symlink).
   procedure Snod_Entry
     (Buf       : Byte_Buffer;
      Node_Pos  : Buffer_Index;
      I         : Natural;
      Count     : Natural;
      S_Off     : Natural;
      Name_Off  : out Unsigned_64;
      Hdr_Addr  : out File_Offset;
      Cache     : out Unsigned_8;
      Error     : out Error_Kind)
   with
     Pre => Count in 1 .. Max_Links
       and then I < Count
       and then S_Off in 2 | 4 | 8
       and then Node_Pos >= Buf'First
       and then Node_Pos + Snod_Node_Bytes (Count, S_Off)
         <= Buf'Last + 1;

   type Heap_Head is record
      Data_Addr : File_Offset;
      Data_Size : Unsigned_64;
   end record;

   --  Heap header: signature, version 0, data size (lengths-sized),
   --  free-list head (skipped), data segment address (offset-sized).
   --  The bound covers the address end byte exactly.
   procedure Parse_Heap_Head
     (Buf     : Byte_Buffer;
      Pos     : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      Head    : out Heap_Head;
      Error   : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + 8 + 2 * S_Len + S_Off <= Buf'Last + 1;

   --  First NUL-terminated name in a heap data-segment chunk: copies
   --  up to Name'Length bytes. No NUL inside the cap, or no bytes at
   --  all, is Truncated (the caller sizes reads at 257 bytes, so a
   --  longer name is honestly too long for Phase 1).
   procedure Heap_Name
     (Seg   : Byte_Buffer;
      Name  : out Byte_Buffer;
      Len   : out Natural;
      Error : out Error_Kind)
   with
     Pre => Seg'First <= Seg'Last
       and then Seg'Last <= Buffer_Index'Last - Max_Name_Len - 1
       and then Name'Length in 1 .. Max_Name_Len;

end Hd5_Spot.Symbol;
