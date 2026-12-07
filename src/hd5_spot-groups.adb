--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

package body Hd5_Spot.Groups is

   use Hd5_Spot.Stream_File;

   Name_Read : constant := 257;
   --  Bytes fetched per link name: longest accepted name plus NUL.

   function Valid_Sizes (S_Off, S_Len : Natural) return Boolean is
     ((S_Off = 2 or else S_Off = 4 or else S_Off = 8)
      and then (S_Len = 2 or else S_Len = 4 or else S_Len = 8));

   --  Read exactly Len bytes at Addr into Buf (1 .. Len).
   procedure Read_Exact
     (H     : Handle;
      Addr  : File_Offset;
      Buf   : out Byte_Buffer;
      Len   : Natural;
      Error : out Error_Kind)
   is
   begin
      Error := Io_Error;
      if Len = 0 or else Len > Buf'Length then
         Error := Bad_Offset;
         return;
      end if;
      Read_At (H, Addr, Buf (Buf'First .. Buf'First + Len - 1), Error);
   end Read_Exact;

   Max_Header_Block : constant := 4096;

   --  Read an object header block: 16-byte prefix first for the
   --  message-area size, then exactly that many bytes. Headers above
   --  Max_Header_Block are Unsupported; short blocks are Io_Error.
   procedure Read_Header_Block
     (H     : Handle;
      Addr  : File_Offset;
      Buf   : out Byte_Buffer;
      Last  : out Natural;
      Error : out Error_Kind)
   is
      Size  : Unsigned_32;
      Total : Natural;
   begin
      Last := Natural (Buf'First) - 1;
      Error := Io_Error;
      if Buf'Length < 24 then
         Error := Bad_Offset;
         return;
      end if;
      Read_Exact (H, Addr, Buf (Buf'First .. Buf'First + 15), 16, Error);
      if Error /= None then
         return;
      end if;
      if Buf (Buf'First) /= 1 then
         Error := Bad_Version;
         return;
      end if;
      Size := Get_U32_LE (Buf, Buf'First + 8);
      if Size > Max_Header_Block - 16 then
         Error := Unsupported;
         return;
      end if;
      Total := 16 + Natural (Size);
      if Total < 24 or else Total > Buf'Length then
         Error := Unsupported;
         return;
      end if;
      Read_Exact
        (H, Addr, Buf (Buf'First .. Buf'First + Total - 1), Total, Error);
      if Error /= None then
         return;
      end if;
      Last := Buf'First + Total - 1;
      Error := None;
   end Read_Header_Block;

   procedure List_Group
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Links       : out Link_Array;
      Count       : out Natural;
      Error       : out Error_Kind)
   is
      Hdr_Buf  : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Table    : Symbol_Table;
      Heap_Hd  : Heap_Head;
      Head_Buf : Byte_Buffer (1 .. 64);
      Node_Buf : Byte_Buffer (1 .. 16_384);
      Snod_Buf : Byte_Buffer (1 .. 16_384);
      Seg_Buf  : Byte_Buffer (1 .. Name_Read);
      Name_Buf : Byte_Buffer (1 .. Buffer_Index (Max_Name_Len));
      B_Head   : Btree_Head;
      S_Count  : Natural;
      E        : Error_Kind;
      To_Visit : array (1 .. Max_Tree_Nodes) of File_Offset;
      Visit_N  : Natural := 0;
      Visit_I  : Natural := 1;
      Snods    : array (1 .. Max_Tree_Nodes) of File_Offset;
      Snod_N   : Natural := 0;
      Name_Len : Natural;
      Total    : Natural := 0;
   begin
      for L in Links'Range loop
         Links (L) := (Len => 0, Name => [others => ' '], Header_Addr => 0);
      end loop;
      Count := 0;
      Error := Bad_Layout;

      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;

      --  Group header -> symbol table (B-tree + heap addresses).
      --  Two-step read: prefix for the size, then the exact block.
      --  Works for headers at any file offset, including near EOF.
      declare
         Hdr_Last : Natural;
      begin
         Read_Header_Block (H, Header_Addr, Hdr_Buf, Hdr_Last, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Parse_Header
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
            S_Off, Table, E);
      end;
      if E /= None then
         Error := E;
         return;
      end if;

      --  Local heap header (data segment base + size).
      Read_Exact
        (H, Table.Heap_Addr, Head_Buf, 8 + 2 * S_Len + S_Off, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Parse_Heap_Head (Head_Buf, Head_Buf'First, S_Off, S_Len, Heap_Hd, E);
      if E /= None then
         Error := E;
         return;
      end if;

      --  Breadth walk over B-tree nodes, starting at the root.
      To_Visit (1) := Table.Btree_Addr;
      Visit_N := 1;
      while Visit_I <= Visit_N loop
         if Visit_N > Max_Tree_Nodes then
            Error := Unsupported;
            return;
         end if;
         Read_Exact
           (H, To_Visit (Visit_I), Head_Buf, 8 + 2 * S_Off, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Parse_Btree_Head (Head_Buf, Head_Buf'First, B_Head, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if B_Head.Level > Unsigned_8 (Max_Tree_Depth) then
            Error := Unsupported;
            return;
         end if;
         Read_Exact
           (H, To_Visit (Visit_I), Node_Buf,
            Btree_Node_Bytes (B_Head.Entries_Used, S_Off, S_Len), E);
         if E /= None then
            Error := E;
            return;
         end if;
         for I in 0 .. B_Head.Entries_Used - 1 loop
            declare
               Key_Off : Unsigned_64;
               Child   : File_Offset;
            begin
               Btree_Entry
                 (Node_Buf, Node_Buf'First, I, B_Head.Entries_Used,
                  S_Off, S_Len, Key_Off, Child, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if B_Head.Level = 0 then
                  if Snod_N = Max_Tree_Nodes then
                     Error := Unsupported;
                     return;
                  end if;
                  Snod_N := Snod_N + 1;
                  Snods (Snod_N) := Child;
               else
                  if Visit_N = Max_Tree_Nodes then
                     Error := Unsupported;
                     return;
                  end if;
                  Visit_N := Visit_N + 1;
                  To_Visit (Visit_N) := Child;
               end if;
            end;
         end loop;
         Visit_I := Visit_I + 1;
      end loop;

      --  SNODs -> link entries -> heap names.
      for S in 1 .. Snod_N loop
         Read_Exact (H, Snods (S), Head_Buf, 8, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Parse_Snod_Head (Head_Buf, Head_Buf'First, S_Count, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Read_Exact
           (H, Snods (S), Snod_Buf, Snod_Node_Bytes (S_Count, S_Off), E);
         if E /= None then
            Error := E;
            return;
         end if;
         for I in 0 .. S_Count - 1 loop
            declare
               Name_Off : Unsigned_64;
               Hdr_Addr : File_Offset;
               Cache    : Unsigned_8;
               Want     : Natural;
            begin
               Snod_Entry
                 (Snod_Buf, Snod_Buf'First, I, S_Count, S_Off,
                  Name_Off, Hdr_Addr, Cache, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if Cache = 2 then
                  Error := Unsupported;
                  return;
               end if;
               if Hdr_Addr = Unsigned_64'Last then
                  Error := Unsupported;
                  return;
               end if;
               if Name_Off > Heap_Hd.Data_Size then
                  Error := Bad_Offset;
                  return;
               end if;
               if Name_Off > Unsigned_64'Last - Heap_Hd.Data_Addr then
                  Error := Bad_Offset;
                  return;
               end if;
               Want := Name_Read;
               if Unsigned_64 (Want) > Heap_Hd.Data_Size - Name_Off then
                  Want := Natural (Heap_Hd.Data_Size - Name_Off);
               end if;
               if Want = 0 then
                  Error := Truncated;
                  return;
               end if;
               Read_Exact
                 (H, Heap_Hd.Data_Addr + Name_Off, Seg_Buf, Want, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               Heap_Name (Seg_Buf (1 .. Buffer_Index (Want)),
                 Name_Buf, Name_Len, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if Total = Max_Links then
                  Error := Unsupported;
                  return;
               end if;
               Total := Total + 1;
               Links (Total).Len := Name_Len;
               Links (Total).Header_Addr := Hdr_Addr;
               for C in 1 .. Name_Len loop
                  Links (Total).Name (C) :=
                    Character'Val (Name_Buf (Buffer_Index (C)));
               end loop;
            end;
         end loop;
      end loop;

      Count := Total;
      Error := None;
   end List_Group;

   procedure Resolve_Path
     (H           : Handle;
      Root_Addr   : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Path        : String;
      Header_Addr : out File_Offset;
      Error       : out Error_Kind)
   is
      Links : Link_Array;
      Count : Natural;
      E     : Error_Kind;
      Cur   : File_Offset := Root_Addr;
      Start : Positive := Path'First;
      Stop  : Natural;
      Found : Boolean;
   begin
      Header_Addr := Root_Addr;
      Error := Bad_Layout;

      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      if Path'Length = 0 or else Path = "/" then
         Header_Addr := Root_Addr;
         Error := None;
         return;
      end if;

      for Comp in 1 .. Max_Components + 1 loop
         --  Next '/'-terminated component (leading '/' skipped).
         while Start <= Path'Last and then Path (Start) = '/' loop
            Start := Start + 1;
         end loop;
         exit when Start > Path'Last;
         Stop := Start;
         while Stop <= Path'Last and then Path (Stop) /= '/' loop
            Stop := Stop + 1;
         end loop;
         if Comp > Max_Components
           or else Stop - Start > Max_Comp_Len
         then
            Error := Unsupported;
            return;
         end if;
         List_Group (H, Cur, S_Off, S_Len, Links, Count, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Found := False;
         for L in 1 .. Count loop
            if Links (L).Len = Stop - Start
              and then Links (L).Name (1 .. Links (L).Len)
                = Path (Start .. Stop - 1)
            then
               Cur := Links (L).Header_Addr;
               Found := True;
               exit;
            end if;
         end loop;
         if not Found then
            Error := Not_Found;
            return;
         end if;
         Start := Stop;
      end loop;

      Header_Addr := Cur;
      Error := None;
   end Resolve_Path;

end Hd5_Spot.Groups;
