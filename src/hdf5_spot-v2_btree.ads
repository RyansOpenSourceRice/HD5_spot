--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Version-2 B-tree header and node parsing (HDF5 File Format
--  Specification III.A.2). Used by dense group/attribute storage
--  (record types 5 and 8) and by the fractal heap's huge-object
--  index (record type 1). Every node checksum is verified; the child
--  pointer widths and total-record widths are derived from the node
--  size and record size exactly as the specification prescribes.
--
--  This unit is pure: it parses caller-supplied bytes. The bounded
--  traversal lives in Groups/Links/Attributes where file I/O lives.

pragma SPARK_Mode (On);

with Hdf5_Spot.Dataset;

package Hdf5_Spot.V2_Btree is

   --  Depth is a 16-bit field, but a node holds at least one record
   --  and two children, so 64 levels already exceed the 64-bit
   --  address space. Deeper headers are corrupt.
   Max_Depth : constant Positive := 64;

   --  HDF5's largest practical node is far below this; the cap keeps
   --  every read in a fixed buffer and is checked before parsing.
   Max_Node_Bytes : constant Positive := 65_536;

   --  Record types this reader understands.
   Type_Huge_Indirect : constant Unsigned_8 := 1;
   Type_Link_Name     : constant Unsigned_8 := 5;
   Type_Attr_Name     : constant Unsigned_8 := 8;
   Type_Chunk         : constant Unsigned_8 := 10;
   Type_Chunk_Filtered : constant Unsigned_8 := 11;

   type Header is record
      Btype     : Unsigned_8;
      Node_Size : Natural;
      Rec_Size  : Natural;
      Depth     : Natural;
      Root      : Unsigned_64;
      Root_NRec : Natural;
      Total     : Unsigned_64;
   end record;

   function Valid (H : Header) return Boolean is
     (H.Node_Size in 12 .. Max_Node_Bytes
      and then H.Rec_Size in 1 .. H.Node_Size
      and then H.Depth <= Max_Depth);

   type Capacity_Array is array (Natural range <>) of Natural;
   type Width_Array is array (Natural range <>) of Natural;
   type Count_Array is array (Natural range <>) of Unsigned_64;

   --  Derived per-level layout. Level 0 is a leaf; the root is at
   --  Depth. Caps (L) is the maximum records in a level-L node,
   --  NRec_W (L) the byte width of a child's record count in a
   --  level-L node, Total_W (L) the byte width of a child's total
   --  record count (0 for twigs, whose child is a leaf), and
   --  Total_Caps (L) the maximum records in a level-L subtree.
   type Layout is record
      Caps       : Capacity_Array (0 .. Max_Depth);
      Total_Caps : Count_Array (0 .. Max_Depth);
      NRec_W     : Width_Array (0 .. Max_Depth);
      Total_W    : Width_Array (0 .. Max_Depth);
   end record;

   function Header_Bytes (S_Off, S_Len : Natural) return Natural is
     (22 + S_Off + S_Len)
   with
     Pre => S_Off in 2 | 4 | 8 and then S_Len in 2 | 4 | 8,
     Post => Header_Bytes'Result in 26 .. 38;

   --  Parse BTHD at Buf (Pos .. Pos + Header_Bytes - 1).
   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header;
      Error : out Error_Kind)
   with
     Post => (if Error = None then Valid (Info)),
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Header_Bytes (S_Off, S_Len)) - 1
         <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Derive the per-level capacities and pointer field widths.
   procedure Compute_Layout
     (Info  : Header;
      S_Off : Natural;
      L     : out Layout;
      Error : out Error_Kind)
   with
     Pre => Valid (Info) and then S_Off in 2 | 4 | 8;

   --  Validate one node: signature, version, type, record count, and
   --  the trailing Jenkins checksum over Info.Node_Size bytes.
   procedure Check_Node
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Info  : Header;
      L     : Layout;
      Level : Natural;
      NRec  : Natural;
      S_Off : Natural;
      Error : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Level <= Info.Depth
       and then NRec <= L.Caps (Level)
       and then L.Caps (Level) >= 1
       and then S_Off in 2 | 4 | 8
       and then NRec <= Max_Node_Bytes
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Node_Size) - 1 <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Record start position inside a validated node.
   procedure Record_Pos
     (Pos   : Buffer_Index;
      Info  : Header;
      Index : Natural;
      Rec_At : out Buffer_Index;
      Error : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Pos >= 1
       and then Index <= Max_Node_Bytes;

   --  Child pointer triplet accessor for an internal node.
   procedure Child_Ptr
     (Buf       : Byte_Buffer;
      Pos       : Buffer_Index;
      Info      : Header;
      L         : Layout;
      Level     : Natural;
      NRec      : Natural;
      Index     : Natural;
      S_Off     : Natural;
      Addr      : out File_Offset;
      Child_N   : out Natural;
      Total_N   : out Unsigned_64;
      Error     : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Level in 1 .. Info.Depth
       and then Index <= NRec
       and then L.NRec_W (Level) in 1 .. 8
       and then L.Total_W (Level) in 0 .. 8
       and then S_Off in 2 | 4 | 8
       and then Pos + Buffer_Index (Info.Node_Size) - 1 <= Buf'Last
       and then NRec <= Max_Node_Bytes
       and then Index <= Max_Node_Bytes
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Node_Size) - 1 <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Record decoders. Rec_Size is validated against the record type
   --  by each decoder, so a mismatched tree is Bad_Layout.
   procedure Link_Name_Record
     (Buf    : Byte_Buffer;
      Pos    : Buffer_Index;
      Info   : Header;
      Id_Len : Natural;
      Hash   : out Unsigned_32;
      Id_Pos : out Buffer_Index;
      Error  : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Rec_Size) - 1 <= Buf'Last
       and then Id_Len in 1 .. 64;

   procedure Attr_Name_Record
     (Buf    : Byte_Buffer;
      Pos    : Buffer_Index;
      Info   : Header;
      Hash   : out Unsigned_32;
      Id_Pos : out Buffer_Index;
      Error  : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Rec_Size) - 1 <= Buf'Last;

   --  Chunk index record (types 10/11): Rank 8-byte scaled offsets,
   --  then the chunk address, then (filtered) a stored-size field
   --  whose width is derived from Rec_Size and the filter mask.
   procedure Chunk_Record
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      Info     : Header;
      Rank     : Natural;
      S_Off    : Natural;
      Filtered : Boolean;
      Origin   : out Dataset.Dim_Array;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Rank in 1 .. Dataset.Max_Dims
       and then S_Off in 2 | 4 | 8
       and then (if Filtered then
                   Info.Rec_Size >= Rank * 8 + S_Off + 4
                 else
                   Info.Rec_Size >= Rank * 8 + S_Off)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Rec_Size) - 1 <= Buf'Last;

   procedure Huge_Record
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Info  : Header;
      S_Off : Natural;
      S_Len : Natural;
      Addr  : out File_Offset;
      Len   : out Unsigned_64;
      Id    : out Unsigned_64;
      Error : out Error_Kind)
   with
     Pre => Valid (Info)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Info.Rec_Size) - 1 <= Buf'Last
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8;

   --  Little-endian field of Width bytes (1 .. 8).
   function Get_Var
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Width : Natural) return Unsigned_64
   with
     Pre => Width in 1 .. 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Width) - 1 <= Buf'Last;

end Hdf5_Spot.V2_Btree;
