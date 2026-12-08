--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Hd5_Spot.Writer;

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

   --  Read one version-1 object header plus any continuation blocks
   --  into a single normalized image: a fake v1 prefix (version 1,
   --  message count, message-area size) then 8-byte aligned
   --  messages, continuation messages consumed. Version-2 headers,
   --  over-cap images, and deeper chains are Unsupported; short
   --  reads are Io_Error.
   procedure Read_Header
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Buf         : out Byte_Buffer;
      Last        : out Natural;
      Error       : out Error_Kind)
   is
      Prefix   : Byte_Buffer (1 .. 16);
      Stage    : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Size : Unsigned_32;
      Base     : Buffer_Index;
      Img_Used : Natural := 0;
      Msg_N    : Natural := 0;
      Q_Addr   : array (1 .. Max_Chain_Blocks) of File_Offset;
      Q_Len    : array (1 .. Max_Chain_Blocks) of Natural;
      Q_N      : Natural := 0;
      Q_I      : Natural := 1;
      Cur_Addr : File_Offset := Header_Addr;
      Cur_Len  : Natural := 0;
      First    : Boolean := True;
      E        : Error_Kind;
   begin
      Last := Natural (Buf'First) - 1;
      Error := Io_Error;
      if Buf'Length < 24 then
         Error := Bad_Offset;
         return;
      end if;
      for I in Buf'Range loop
         Buf (I) := 0;
      end loop;
      Base := Buf'First;

      loop
         --  Fetch the next block: the header's message area first
         --  (prefix already verified), then each queued
         --  continuation block raw.
         if First then
            Read_Exact (H, Cur_Addr, Prefix, 16, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Prefix (1) /= 1 then
               Error := Bad_Version;
               return;
            end if;
            Hdr_Size := Get_U32_LE (Prefix, 9);
            if Hdr_Size > Unsigned_32 (Header_Chunk - 16) then
               Error := Unsupported;
               return;
            end if;
            if Cur_Addr > Unsigned_64'Last - 16 then
               Error := Bad_Offset;
               return;
            end if;
            Cur_Addr := Cur_Addr + 16;
            Cur_Len := Natural (Hdr_Size);
            First := False;
         end if;
         if Cur_Len > 0 then
            Read_Exact
              (H, Cur_Addr,
               Stage (Stage'First .. Stage'First + Cur_Len - 1),
               Cur_Len, E);
            if E /= None then
               Error := E;
               return;
            end if;
         end if;

         --  Walk the block: copy plain messages into the image,
         --  queue continuation targets.
         declare
            P : Natural := 1;
         begin
            while P <= Cur_Len loop
               if P + 7 > Cur_Len then
                  Error := Truncated;
                  return;
               end if;
               declare
                  T    : constant Unsigned_16 :=
                    Get_U16_LE (Stage, Stage'First + (P - 1));
                  S    : constant Unsigned_16 :=
                    Get_U16_LE (Stage, Stage'First + (P + 1));
                  Need : constant Natural := 8 + Natural (S);
                  Adv  : constant Natural :=
                    Need + ((-(Integer (S))) mod 8);
               begin
                  if Natural (S) > Header_Chunk then
                     Error := Unsupported;
                     return;
                  end if;
                  if P + Need - 1 > Cur_Len then
                     Error := Truncated;
                     return;
                  end if;
                  if T = Msg_Continuation then
                     if Natural (S) < S_Off + S_Len then
                        Error := Bad_Offset;
                        return;
                     end if;
                     declare
                        Off : constant Unsigned_64 :=
                          Get_Offset_LE
                            (Stage, Stage'First + (P + 7), S_Off);
                        Len : constant Unsigned_64 :=
                          Get_Offset_LE
                            (Stage, Stage'First + (P + 7 + S_Off),
                             S_Len);
                     begin
                        if Len = 0 then
                           null;
                        elsif Off = Unsigned_64'Last
                          or else Len > Unsigned_64 (Header_Chunk)
                          or else Off > Unsigned_64'Last - Len
                        then
                           Error := Bad_Offset;
                           return;
                        else
                           if Q_N = Max_Chain_Blocks then
                              Error := Unsupported;
                              return;
                           end if;
                           Q_N := Q_N + 1;
                           Q_Addr (Q_N) := Off;
                           Q_Len (Q_N) := Natural (Len);
                        end if;
                     end;
                  elsif T = 16#0000# then
                     --  NIL padding carries no info; drop it so the
                     --  parser never sees large pad messages.
                     null;
                  else
                     if Msg_N = 64 then
                        Error := Unsupported;
                        return;
                     end if;
                     if Img_Used + Adv > Buf'Length - 16 then
                        Error := Unsupported;
                        return;
                     end if;
                     for I in 0 .. Need - 1 loop
                        Buf (Base + 16 + Img_Used + I) :=
                          Stage (Stage'First + (P - 1) + I);
                     end loop;
                     for I in Need .. Adv - 1 loop
                        Buf (Base + 16 + Img_Used + I) := 0;
                     end loop;
                     Img_Used := Img_Used + Adv;
                     Msg_N := Msg_N + 1;
                  end if;
                  P := P + Adv;
               end;
            end loop;
         end;

         exit when Q_I > Q_N;
         Cur_Addr := Q_Addr (Q_I);
         Cur_Len := Q_Len (Q_I);
         Q_I := Q_I + 1;
      end loop;

      --  Fake v1 prefix over the assembled messages.
      Buf (Base) := 1;
      Buf (Base + 1) := 0;
      Buf (Base + 2) := Unsigned_8 (Msg_N);
      Buf (Base + 3) := Unsigned_8 (Shift_Right (Unsigned_16 (Msg_N), 8));
      Buf (Base + 4) := 0;
      Buf (Base + 5) := 0;
      Buf (Base + 6) := 0;
      Buf (Base + 7) := 0;
      Buf (Base + 8) := Unsigned_8 (Unsigned_32 (Img_Used) and 16#FF#);
      Buf (Base + 9) :=
        Unsigned_8 ((Shift_Right (Unsigned_32 (Img_Used), 8)) and 16#FF#);
      Buf (Base + 10) :=
        Unsigned_8 ((Shift_Right (Unsigned_32 (Img_Used), 16)) and 16#FF#);
      Buf (Base + 11) :=
        Unsigned_8 ((Shift_Right (Unsigned_32 (Img_Used), 24)) and 16#FF#);
      Buf (Base + 12) := 0;
      Buf (Base + 13) := 0;
      Buf (Base + 14) := 0;
      Buf (Base + 15) := 0;
      Last := Natural (Base) + 16 + Img_Used - 1;
      Error := None;
   end Read_Header;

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
         Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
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

   procedure List_Attributes
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Attrs       : out Attributes.Attr_Name_Array;
      Count       : out Natural;
      Error       : out Error_Kind)
   is
      Hdr_Buf  : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Last : Natural;
      E        : Error_Kind;
   begin
      for N in Attrs'Range loop
         Attrs (N) := (Len => 0, Text => [others => 0]);
      end loop;
      Count := 0;
      Error := Bad_Layout;

      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Attributes.List_Names
        (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
         S_Off, S_Len, Attrs, Count, E);
      Error := E;
   end List_Attributes;

   procedure Attribute_Size
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Name        : String;
      Size        : out Unsigned_64;
      Error       : out Error_Kind)
   is
      Hdr_Buf : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Last : Natural;
      Want    : Byte_Buffer (1 .. Buffer_Index (Attributes.Max_Attr_Name));
      Class   : Unsigned_8;
      E_Size  : Positive;
      D_Pos   : Buffer_Index;
      D_Len   : Natural;
      E       : Error_Kind;
   begin
      Size := 0;
      Error := Bad_Layout;

      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      if Name'Length = 0
        or else Name'Length > Attributes.Max_Attr_Name
      then
         Error := Not_Found;
         return;
      end if;
      for I in 1 .. Name'Length loop
         Want (Buffer_Index (I)) :=
           Unsigned_8 (Character'Pos (Name (Name'First + (I - 1))));
      end loop;
      Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Attributes.Find_Value
        (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
         S_Off, S_Len, Want (1 .. Buffer_Index (Name'Length)),
         Class, E_Size, D_Pos, D_Len, E);
      if E = None then
         Size := Unsigned_64 (D_Len);
      end if;
      Error := E;
   end Attribute_Size;

   procedure Read_Attribute
     (H           : Stream_File.Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Name        : String;
      Value       : out Byte_Buffer;
      Len         : out Natural;
      Error       : out Error_Kind)
   is
      Hdr_Buf : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Last : Natural;
      Want    : Byte_Buffer (1 .. Buffer_Index (Attributes.Max_Attr_Name));
      Class   : Unsigned_8;
      E_Size  : Positive;
      D_Pos   : Buffer_Index;
      D_Len   : Natural;
      E       : Error_Kind;
   begin
      for I in Value'Range loop
         Value (I) := 0;
      end loop;
      Len := 0;
      Error := Bad_Layout;

      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      if Name'Length = 0
        or else Name'Length > Attributes.Max_Attr_Name
      then
         Error := Not_Found;
         return;
      end if;
      for I in 1 .. Name'Length loop
         Want (Buffer_Index (I)) :=
           Unsigned_8 (Character'Pos (Name (Name'First + (I - 1))));
      end loop;
      Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Attributes.Find_Value
        (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
         S_Off, S_Len, Want (1 .. Buffer_Index (Name'Length)),
         Class, E_Size, D_Pos, D_Len, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if D_Len > Value'Length then
         Error := No_Space;
         return;
      end if;
      for I in 1 .. D_Len loop
         Value (Value'First + (I - 1)) := Hdr_Buf (D_Pos + (I - 1));
      end loop;
      Len := D_Len;
      Error := None;
   end Read_Attribute;

   procedure Resolve_Single_Chunk
     (H         : Stream_File.Handle;
      View      : Dataset.Dataset_View;
      S_Off     : Natural;
      Data_Addr : out File_Offset;
      Error     : out Error_Kind)
   is
      Node : Byte_Buffer (1 .. 512) := [others => 0];
      E    : Error_Kind;
   begin
      Data_Addr := 0;
      Error := Bad_Layout;
      if not View.Is_Chunked then
         return;
      end if;
      if not Valid_Sizes (S_Off, 8) then
         Error := Bad_Version;
         return;
      end if;
      if View.Rank not in 1 .. Dataset.Max_Dims
        or else View.Data_Size = 0
      then
         Error := Unsupported;
         return;
      end if;
      if View.Is_Filtered then
         Error := Unsupported;
         return;
      end if;
      Stream_File.Read_At (H, View.Chunk_Btree, Node, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Dataset.Parse_Single_Chunk_Node
        (Node, Node'First, S_Off, View.Rank,
         View.Data_Size, Data_Addr, E);
      Error := E;
   end Resolve_Single_Chunk;

   procedure Resolve_Chunk_List
     (H     : Stream_File.Handle;
      View  : Dataset.Dataset_View;
      S_Off : Natural;
      Plan  : out Dataset.Chunk_Plan;
      Error : out Error_Kind)
   is
      Node : Byte_Buffer (1 .. 8_192) := [others => 0];
      E    : Error_Kind;
      Used : Natural;
      Key_Size : Natural;
      Need     : Natural;
   begin
      for I in Plan.Entries'Range loop
         Plan.Entries (I) :=
           (Origin => [others => 0], Addr => 0, Stored_Size => 0);
      end loop;
      Plan.Count := 0;
      Plan.Chunk_Bytes := 0;
      Error := Bad_Layout;
      if not View.Is_Chunked then
         return;
      end if;
      if not Valid_Sizes (S_Off, 8) then
         Error := Bad_Version;
         return;
      end if;
      if View.Rank not in 1 .. Dataset.Max_Dims
        or else View.Data_Size = 0
      then
         Error := Unsupported;
         return;
      end if;
      --  Two-step node read: 64-byte probe for the entry count,
      --  then the exact node (8 KiB prefix would run past EOF on
      --  small files since Read_At is exact).
      Stream_File.Read_At (H, View.Chunk_Btree, Node (1 .. 64), E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Node (1) /= Character'Pos ('T')
        or else Node (2) /= Character'Pos ('R')
        or else Node (3) /= Character'Pos ('E')
        or else Node (4) /= Character'Pos ('E')
      then
         Error := Unsupported;
         return;
      end if;
      if Node (5) /= 1 or else Node (6) /= 0 then
         Error := Unsupported;
         return;
      end if;
      Used := Natural (Hd5_Spot.Get_U16_LE (Node, Node'First + 6));
      if Used not in 1 .. Dataset.Max_Chunks then
         Error := Unsupported;
         return;
      end if;
      Key_Size := 8 + (View.Rank + 1) * 8;
      Need := 24 + Used * (Key_Size + S_Off) + 4;
      if Need > Node'Length or else Need < 64 then
         Error := Unsupported;
         return;
      end if;
      if Need > 64 then
         Stream_File.Read_At
           (H, View.Chunk_Btree, Node (1 .. Buffer_Index (Need)), E);
         if E /= None then
            Error := E;
            return;
         end if;
      end if;
      Dataset.Parse_Chunk_Node
        (Node, Node'First, S_Off, View, Plan, E);
      Error := E;
   end Resolve_Chunk_List;

   procedure Create_Dataset_File
     (Path    : String;
      Name    : String;
      Rank    : Natural;
      Dims    : Dataset.Dim_Array;
      D_Class : Unsigned_8;
      D_Flags : Unsigned_8;
      D_Size  : Natural;
      Data    : Byte_Buffer;
      Error   : out Error_Kind)
   is
      use Hd5_Spot.Writer;
      Layout : File_Layout;
      Img    : Byte_Buffer (1 .. Buffer_Index (4096));
      Last   : Natural := 0;
      H      : Stream_File.Handle;
      E      : Error_Kind;
      Sent   : Unsigned_64 := 0;
   begin
      Error := Bad_Layout;

      if Name'Length = 0 or else Name'Length > 256 then
         return;
      end if;
      for I in 1 .. Name'Length loop
         if Name (Name'First + (I - 1)) = '/' then
            Error := Unsupported;
            return;
         end if;
      end loop;

      Plan_Dataset_File
        (Name'Length, Rank, Dims, D_Class, D_Flags, D_Size,
         Unsigned_64 (Data'Length), Layout, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Layout.Meta_End > 4096 then
         Error := Unsupported;
         return;
      end if;

      --  One contiguous metadata image: superblock, group header,
      --  B-tree, SNOD, heap, dataset header. Sizes match the plan
      --  by construction; the checks below turn any drift into an
      --  error instead of a corrupt file.
      Encode_Superblock (Img, Last, Layout.Eof_At, Layout.Root_Addr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Root_Addr then
         Error := Bad_Layout;
         return;
      end if;
      Encode_Group_Header
        (Img, Last, Layout.Btree_Addr, Layout.Heap_Addr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Btree_Addr then
         Error := Bad_Layout;
         return;
      end if;
      Encode_Btree_1 (Img, Last, Layout.Snod_Addr, 8, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Snod_Addr then
         Error := Bad_Layout;
         return;
      end if;
      Encode_Snod_1 (Img, Last, 8, Layout.Dset_Addr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Heap_Addr then
         Error := Bad_Layout;
         return;
      end if;
      Encode_Heap (Img, Last, Name, Layout.Heap_Seg, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Dset_Addr then
         Error := Bad_Layout;
         return;
      end if;
      Encode_Dataset_Header
        (Img, Last, Rank, Dims, D_Class, D_Flags, D_Size,
         Layout.Data_Addr, Layout.Data_Size, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Data_Addr then
         Error := Bad_Layout;
         return;
      end if;

      Stream_File.Create_Write (Path, H, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Stream_File.Write_At
        (H, 0, Img (Img'First .. Img'First + Natural (Layout.Meta_End) - 1), E);
      if E /= None then
         Stream_File.Close (H);
         Error := E;
         return;
      end if;
      while Sent < Unsigned_64 (Data'Length) loop
         declare
            Want : constant Unsigned_64 :=
              Unsigned_64'Min
                (Unsigned_64 (Data'Length) - Sent,
                 Unsigned_64 (Max_Read_Chunk));
            First : constant Buffer_Index :=
              Data'First + Natural (Sent);
            Got : constant Natural := Natural (Want);
         begin
            Stream_File.Write_At
              (H, Layout.Data_Addr + Sent,
               Data (First .. First + Got - 1), E);
            if E /= None then
               Stream_File.Close (H);
               Error := E;
               return;
            end if;
            Sent := Sent + Want;
         end;
      end loop;
      Stream_File.Close (H);
      Error := None;
   end Create_Dataset_File;

end Hd5_Spot.Groups;
