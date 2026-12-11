--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  New-style ("compact") group links: Link Info message 0x0002 and
--  Link message 0x0006 inside a normalized version-1-shaped object
--  header image. Only hard links are accepted. A Link Info message
--  with defined fractal-heap or name-index addresses means the group
--  stores its links densely; that layout needs the fractal heap and
--  version-2 B-tree and is Unsupported here (never silently empty).
--
--  Layouts per the HDF5 File Format Specification IV.A.2.c and
--  IV.A.2.g (see DESIGN.md References).

pragma SPARK_Mode (On);


package Hdf5_Spot.Links is

   Max_Link_Name : constant Positive := 256;
   Max_Links     : constant Positive := 256;

   type Link_Info is record
      Len    : Natural;
      Name   : String (1 .. Max_Link_Name);
      Target : File_Offset;
   end record;

   type Link_Array is
     array (Positive range 1 .. Max_Links) of Link_Info;

   --  Walk one normalized header image (fake v1 prefix from
   --  Groups.Read_Header) and collect its compact links. Requires a
   --  Link Info message with undefined dense-storage addresses; a
   --  group without one is Unsupported, so a dense group can never
   --  look empty. Soft, external and user-defined links are
   --  Unsupported. Names are 1 .. Max_Link_Name bytes.
   procedure List_Compact
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      Links   : out Link_Array;
      Count   : out Natural;
      Error   : out Error_Kind)
   with
     Pre => Hdr_Pos >= Buf'First
       and then Hdr_Pos + 23 <= Buf'Last + 1
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Buf'Last <= Buffer_Index'Last - 70_000;

   --  Parse one Link message body (version 1) from a compact header
   --  image or a dense fractal-heap object. Hard links only; the
   --  name must fit Name and is copied unpadded. Undefined targets
   procedure Parse_Link_Body
     (Buf       : Byte_Buffer;
      Body_Pos  : Buffer_Index;
      Body_Size : Natural;
      S_Off     : Natural;
      Name      : out String;
      Len       : out Natural;
      Target    : out File_Offset;
      Error     : out Error_Kind)
   with
     Pre => Body_Pos >= Buf'First
       and then Body_Size in 1 .. 65_536
       and then Body_Pos + Buffer_Index (Body_Size) <= Buf'Last + 1
       and then S_Off in 2 | 4 | 8
       and then Name'First <= 1_000_000
       and then Buf'Last <= Buffer_Index'Last - 70_000;


   --  Locate the Link Info message in a normalized header image and
   --  report whether links are compact or dense. Dense groups also
   --  return the fractal-heap and name-index addresses.
   procedure Dense_Info
     (Buf      : Byte_Buffer;
      Hdr_Pos  : Buffer_Index;
      S_Off    : Natural;
      S_Len    : Natural;
      Has_Info : out Boolean;
      Compact  : out Boolean;
      Heap     : out Unsigned_64;
      Btree    : out Unsigned_64;
      Error    : out Error_Kind)
   with
     Pre => Hdr_Pos >= Buf'First
       and then Hdr_Pos + 23 <= Buf'Last + 1
       and then S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Buf'Last <= Buffer_Index'Last - 70_000;

end Hdf5_Spot.Links;
