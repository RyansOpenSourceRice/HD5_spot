--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  Fixed Array chunk index (HDF5 layout message versions 4/5, index
--  type 3): the FAHD header and the FADB data block, paged or
--  unpaged, with filtered or unfiltered entry forms. The array may
--  hold any number of entries; a data block larger than one page is
--  split into pages with a page-init bitmap. Every checksum (header,
--  data-block prefix, page) is verified.
--
--  Layouts per the HDF5 File Format Specification VII.C (see
--  DESIGN.md References).

pragma SPARK_Mode (On);

with Hdf5_Spot.Dataset;

package Hdf5_Spot.Fixed_Array is

   Max_Header_Bytes : constant Positive := 64;

   --  A single page (or an unpaged data block) must fit this buffer.
   --  libhdf5 picks page bits to keep pages around 4 KiB; 64 KiB is a
   --  resource bound, not a count cap.
   Max_Page_Bytes : constant Positive := 65_532;
   --  Entries per page (65_532) plus the trailing checksum stay within
   --  Object_Header.Checksum_OK's 65_536-byte bound.

   --  Page bits are rejected above this so Page_Entries cannot
   --  overflow; the byte cap above is the real bound.
   Max_Page_Bits : constant Natural := 20;

   type Header_Info is record
      Client      : Unsigned_8;
      Entry_Size  : Natural;
      Page_Bits   : Natural;
      Max_Entries : Unsigned_64;
      Data_Addr   : File_Offset;
   end record;

   function Header_Bytes (S_Off, S_Len : Natural) return Natural is
     (12 + S_Off + S_Len)
   with Pre => S_Off in 2 | 4 | 8 and then S_Len in 2 | 4 | 8;

   function Page_Entries (Page_Bits : Natural) return Unsigned_64 is
     (if Page_Bits > Max_Page_Bits then 0
      else Shift_Left (Unsigned_64 (1), Page_Bits));

   function Paged (Info : Header_Info) return Boolean is
     (Info.Max_Entries > Page_Entries (Info.Page_Bits));

   function Pages (Info : Header_Info) return Unsigned_64 is
     (if Page_Entries (Info.Page_Bits) = 0 then 0
      else Info.Max_Entries / Page_Entries (Info.Page_Bits)
        + (if Info.Max_Entries mod Page_Entries (Info.Page_Bits) = 0
           then 0 else 1))
   with Pre => Info.Page_Bits <= Max_Page_Bits;

   function Bitmap_Bytes (NPages : Unsigned_64) return Natural is
     (Natural (NPages / 8 + (if NPages mod 8 = 0 then 0 else 1)))
   with Pre => NPages <= Unsigned_64 (Natural'Last);

   --  Entries in one page (the last page may be short).
   function Entries_In_Page
     (Info : Header_Info; Page : Unsigned_64) return Unsigned_64
   with Pre => Info.Page_Bits <= Max_Page_Bits;

   --  Bytes occupied by one page, including the trailing checksum.
   function Page_Bytes
     (Info : Header_Info; Page : Unsigned_64) return Natural
   with Pre => Info.Page_Bits <= Max_Page_Bits
     and then Info.Entry_Size in 1 .. 32;

   --  Prefix of a paged FADB: signature(4) version(1) client(1)
   --  header address(S_Off) page bitmap(ceil(npages/8)) checksum(4).
   function Prefix_Bytes
     (Info : Header_Info; S_Off : Natural) return Natural
   with Pre => Info.Page_Bits <= Max_Page_Bits
     and then S_Off in 2 | 4 | 8;

   --  Unpaged data block: signature(4) version(1) client(1) header
   --  address(S_Off) entries checksum(4).
   function Block_Bytes
     (Info : Header_Info; S_Off : Natural) return Natural
   with Pre => S_Off in 2 | 4 | 8 and then Info.Entry_Size in 1 .. 32;

   --  Parse FAHD at Buf (Pos .. Pos + Header_Bytes - 1).
   procedure Parse_Header
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      S_Off : Natural;
      S_Len : Natural;
      Info  : out Header_Info;
      Error : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then S_Len in 2 | 4 | 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Header_Bytes (S_Off, S_Len)) - 1
         <= Buf'Last
       and then Buf'Last <= Buffer_Index'Last - 16_384;

   --  Verify the paged FADB prefix at Pos and check the header
   --  address and client id. The page bitmap starts at
   --  Pos + 6 + S_Off; uses Pages (Info).
   procedure Parse_Paged_Prefix
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Info     : Header_Info;
      Hdr_Addr : File_Offset;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then Info.Page_Bits <= Max_Page_Bits
       and then Prefix_Bytes (Info, S_Off) in 6 .. 65_536
       and then Pos >= Buf'First
       and then Pos <= Buffer_Index'Last - 65_536
       and then Buf'Last <= Buffer_Index'Last - 16_384
       and then Pos + Buffer_Index (6 + S_Off) - 1 <= Buf'Last
       and then Pos + Buffer_Index (Prefix_Bytes (Info, S_Off)) - 1
         <= Buf'Last;

   function Page_Initialized
     (Buf        : Byte_Buffer;
      Prefix_Pos : Buffer_Index;
      S_Off      : Natural;
      Page       : Unsigned_64) return Boolean
   with
     Pre => S_Off in 2 | 4 | 8
       and then Prefix_Pos >= Buf'First
       and then Page <= Unsigned_64 (Natural'Last);

   --  Verify one page's checksum (the trailing four bytes cover the
   --  page entries). Bytes must be exactly Page_Bytes.
   procedure Check_Page
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Bytes : Natural;
      Error : out Error_Kind)
   with
     Pre => Pos >= Buf'First
       and then Bytes in 5 .. 65_536
       and then Pos <= Buffer_Index'Last - 65_536
       and then Buf'Last <= Buffer_Index'Last - 16_384
       and then Pos + Buffer_Index (Bytes) - 1 <= Buf'Last;

   --  Decode one entry. Size_W is the filtered stored-size field
   --  width; unfiltered entries use only the address.
   procedure Parse_Entry
     (Buf      : Byte_Buffer;
      Pos      : Buffer_Index;
      S_Off    : Natural;
      Size_W   : Natural;
      Filtered : Boolean;
      Raw      : out Dataset.Chunk_Raw;
      Error    : out Error_Kind)
   with
     Pre => S_Off in 2 | 4 | 8
       and then (if Filtered then Size_W in 1 .. 8 else Size_W = 0)
       and then Pos >= Buf'First
       and then Pos + Buffer_Index
         ((if Filtered then S_Off + Size_W + 4 else S_Off)) - 1
         <= Buf'Last;

end Hdf5_Spot.Fixed_Array;
