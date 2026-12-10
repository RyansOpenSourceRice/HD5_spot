--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Group traversal orchestration. SPARK_Mode is Off: it drives file
--  I/O between SPARK-parsed steps (header -> symbol table -> B-tree
--  nodes -> SNODs -> heap names) and walks multi-level B-trees with
--  bounded work lists. No step trusts the file: every address is
--  range-checked before the read that uses it, cycles are cut by the
--  node cap, depth by Max_Tree_Depth. Rationale in DESIGN.md.

pragma SPARK_Mode (Off);

with Hd5_Spot.Attributes;
with Hd5_Spot.Dataset;
with Hd5_Spot.Dense;
with Hd5_Spot.Stream_File;
with Hd5_Spot.Symbol; use Hd5_Spot.Symbol;
with Hd5_Spot.Writer;
with System;

package Hd5_Spot.Groups is

   Max_Components : constant Positive := 8;
   Max_Comp_Len   : constant Positive := 255;

   type Link_Info is record
      Len         : Natural;
      Name        : String (1 .. Max_Name_Len);
      Header_Addr : File_Offset;
   end record;

   type Link_Array is
     array (Positive range 1 .. Max_Links) of Link_Info;

   Max_Chain_Blocks : constant Positive := 8;
   --  Continuation blocks followed per header read (modern
   --  writers chain many small OCHK blocks; the assembled image
   --  cap still bounds total metadata).

   --  Read one version-1 or version-2 object header plus any
   --  continuation blocks (raw v1 blocks or checksummed OCHK blocks)
   --  into a single normalized image: a v1 prefix (version 1,
   --  message count, message-area size) then 8-byte aligned
   --  messages, continuation messages consumed. Buf should hold
   --  Symbol.Header_Chunk bytes; over-cap images and deeper chains
   --  are Unsupported, short reads Io_Error, checksum mismatches
   --  Bad_Checksum.
   procedure Read_Header
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Buf         : out Byte_Buffer;
      Last        : out Natural;
      Error       : out Error_Kind);

   --  List one group whose object header sits at Header_Addr.
   --  At most Max_Links entries; larger groups are Unsupported.
   --  Symbolic links are Unsupported (nothing is silently skipped).
   procedure List_Group
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Links       : out Link_Array;
      Count       : out Natural;
      Error       : out Error_Kind);

   --  Resolve "/a/b" (or "a/b", "" and "/" mean the root) starting at
   --  Root_Addr. Missing components are Not_Found. At most
   --  Max_Components of Max_Comp_Len bytes each.
   procedure Resolve_Path
     (H           : Stream_File.Handle;
      Root_Addr   : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Path        : String;
      Header_Addr : out File_Offset;
      Error       : out Error_Kind);

   --  List the attribute names of one object whose header sits at
   --  Header_Addr. At most Max_Attrs entries; attribute messages
   --  that fail structural parse are skipped, larger groups and
   --  version-2 headers are Unsupported.
   procedure List_Attributes
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Attrs       : out Attributes.Attr_Name_Array;
      Count       : out Natural;
      Error       : out Error_Kind);

   --  Size in bytes of one attribute value (scalar, so this is the
   --  element size). Present-but-unreadable data is Unsupported,
   --  absent names are Not_Found.
   procedure Attribute_Size
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Name        : String;
      Size        : out Unsigned_64;
      Error       : out Error_Kind);

   --  Copy one attribute value into Value (1 .. Len on success).
   --  Value must hold the whole value; short buffers are No_Space.
   procedure Read_Attribute
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Name        : String;
      Value       : out Byte_Buffer;
      Len         : out Natural;
      Error       : out Error_Kind);

   --  Resolve one single-chunk unfiltered dataset: read the chunk
   --  B-tree v1 node at View.Chunk_Btree and return the sole chunk
   --  data address. Multi-chunk and truncated nodes are
   --  Unsupported/Truncated/Io_Error (never a misread); filtered
   --  datasets are Unsupported here (use Resolve_Chunk_List plus
   --  Filters). View must have Is_Chunked set by Dataset.Locate.
   procedure Resolve_Single_Chunk
     (H         : Stream_File.Handle;
      View      : Dataset.Dataset_View;
      S_Off     : Natural;
      Data_Addr : out File_Offset;
      Error     : out Error_Kind);

   --  Resolve a chunked dataset (v1 B-tree leaf, Single Chunk, or
   --  unpaged Fixed Array) into a validated chunk map. Accepts
   --  1 .. Dataset.Max_Chunks chunks with exact division
   --  (unfiltered or shuffle/deflate filtered, stored sizes in the
   --  plan); deeper trees, implicit/extensible/v2-B-tree indexes,
   --  partial edges, other-filtered, sparse or overlapping maps are
   --  Unsupported/Truncated/Io_Error (never a misread). View must
   --  have Is_Chunked set by Dataset.Locate.
   procedure Resolve_Chunk_List
     (H     : Stream_File.Handle;
      View  : Dataset.Dataset_View;
      S_Off : Natural;
      S_Len : Natural;
      Plan  : out Dataset.Chunk_Plan;
      Error : out Error_Kind);

   Max_Write_Groups : constant Positive := Hd5_Spot.Writer.Max_Write_Groups;
   Max_Write_Datasets : constant Positive :=
     Hd5_Spot.Writer.Max_Write_Datasets;

   type Group_Name is record
      Len  : Natural;
      Text : String (1 .. 256);
   end record;

   type Group_Name_Array is
     array (Positive range 1 .. Max_Write_Groups) of Group_Name;

   --  One dataset to write: full Path (parent "" means root),
   --  header fields as in Create_Dataset_File, Data_Addr/Len for
   --  the streamed value (each at most Max_Read_Chunk). Chunk_Rank
   --  is 0 for a contiguous dataset; otherwise it equals Rank and
   --  Chunk_Dims holds one dividing chunk size per dimension.
   --  Chunk_Filter selects the pipeline (v0.10.0) and Chunk_Level
   --  is the zlib level (0 .. 9, deflate only).
   type Dataset_Spec is record
      Path_Len  : Natural;
      Path      : String (1 .. 256);
      Rank      : Natural;
      Dims      : Dataset.Dim_Array;
      D_Class   : Unsigned_8;
      D_Flags   : Unsigned_8;
      D_Size    : Natural;
      Data_Addr : System.Address;
      Data_Len  : Unsigned_64;
      Chunk_Rank : Natural;
      Chunk_Dims : Dataset.Dim_Array;
      Chunk_Filter : Hd5_Spot.Writer.Filter_Kind;
      Chunk_Level  : Natural;
   end record;

   type Dataset_Spec_Array is
     array (Positive range 1 .. Max_Write_Datasets) of Dataset_Spec;

   Max_Write_Attrs : constant Positive := Hd5_Spot.Writer.Max_Write_Attrs;
   Max_Write_Attr_Data : constant Positive :=
     Hd5_Spot.Writer.Max_Write_Attr_Data;

   --  One scalar attribute created with the file. Target names the
   --  object: Length 0 is the root group, otherwise a group or
   --  dataset full path (groups exclude root). Name is 1 .. 255
   --  bytes; D_Class is 0 (fixed-point) or 1 (float); D_Flags the
   --  order byte; D_Size the element size (int 1/2/4/8, float
   --  4/8); Data holds D_Size little-endian value bytes.
   type Attr_Spec is record
      Target_Len : Natural;
      Target     : String (1 .. 256);
      Name_Len   : Natural;
      Name       : String (1 .. 256);
      D_Class    : Unsigned_8;
      D_Flags    : Unsigned_8;
      D_Size     : Natural;
      Data       : Byte_Buffer (1 .. Max_Write_Attr_Data);
   end record;

   type Attr_Spec_Array is
     array (Positive range 1 .. Max_Write_Attrs) of Attr_Spec;

   --  Create a new file with nested groups and contiguous datasets:
   --  v2 superblock, one object header per group (B-tree, SNOD,
   --  heap sized for its links), one v1 dataset header per dataset,
   --  then each value streamed from its Data_Addr. Group_Paths
   --  exclude root; dataset parents auto-create intermediate groups
   --  (h5py norm). Children sort by name bytes; empty groups,
   --  over-cap links, and metadata above Max_Write_Meta are
   --  Unsupported. Values above Max_Read_Chunk are No_Space.
   --  Existing files are truncated; partial files may remain on
   --  Io_Error.
   --
   --  Attributes are creation-time only: N_Attrs scalar values are
   --  placed inline in their object's header (root, group, or
   --  dataset), at most Writer.Max_Attrs_Per_Object per object and
   --  Writer.Max_Write_Attrs per file. Dense storage, in-place
   --  append, and continuation emission are later milestones.
   procedure Create_Multi_File
     (File_Path  : String;
      N_Groups   : Natural;
      Groups     : Group_Name_Array;
      N_Datasets : Natural;
      Datasets   : Dataset_Spec_Array;
      N_Attrs    : Natural;
      Attrs      : Attr_Spec_Array;
      Error      : out Error_Kind);

   --  Create a new single-dataset file: v2 superblock, root group
   --  with one link (Name, no slashes), contiguous dataset, then
   --  the value bytes streamed from Data. Rank is 1 .. 8, Dims holds
   --  the current sizes, D_Class is 0 (fixed-point) or 1 (float),
   --  D_Flags the order byte, D_Size the element size. Data'Length
   --  must equal the exact product; partial files on Io_Error are
   --  left in place and reported.
   procedure Create_Dataset_File
     (Path    : String;
      Name    : String;
      Rank    : Natural;
      Dims    : Dataset.Dim_Array;
      D_Class : Unsigned_8;
      D_Flags : Unsigned_8;
      D_Size  : Natural;
      Data    : Byte_Buffer;
      Error   : out Error_Kind);

   --  Storage form of one group's links, from its Link Info message.
   --  Dense groups also expose the fractal-heap and name-index
   --  addresses. A group with neither Link Info nor a Symbol Table
   --  message is Unsupported.
   procedure Link_Storage
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Has_Info    : out Boolean;
      Dense       : out Boolean;
      Heap_Addr   : out File_Offset;
      Btree_Addr  : out File_Offset;
      Error       : out Error_Kind);

   --  Streaming dense-link iteration. Open_Links reads the group
   --  header; when Dense is False the caller uses List_Group instead.
   --  Total is the B-tree record count. Next_Link returns Not_Found
   --  at end of stream.
   type Link_Cursor is limited private;
   procedure Open_Links
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      C           : out Link_Cursor;
      Dense       : out Boolean;
      Total       : out Unsigned_64;
      Error       : out Error_Kind);

   procedure Next_Link
     (H      : Stream_File.Handle;
      C      : in out Link_Cursor;
      Name   : out String;
      Len    : out Natural;
      Target : out File_Offset;
      Error  : out Error_Kind);

   procedure Attr_Storage
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Dense       : out Boolean;
      Heap_Addr   : out File_Offset;
      Btree_Addr  : out File_Offset;
      Error       : out Error_Kind);

   type Attr_Cursor is limited private;
   procedure Open_Attributes
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      C           : out Attr_Cursor;
      Dense       : out Boolean;
      Total       : out Unsigned_64;
      Error       : out Error_Kind);

   procedure Next_Attribute
     (H    : Stream_File.Handle;
      C    : in out Attr_Cursor;
      Name : out String;
      Len  : out Natural;
      Error : out Error_Kind);

private

   type Link_Cursor is limited record
      D : Dense.Link_Cursor;
   end record;

   type Attr_Cursor is limited record
      D : Dense.Attr_Cursor;
   end record;


end Hd5_Spot.Groups;
