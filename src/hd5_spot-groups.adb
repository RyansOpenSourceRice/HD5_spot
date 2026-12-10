--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Hd5_Spot.Filters;
with Hd5_Spot.Fixed_Array;
with Hd5_Spot.Links;
with Hd5_Spot.Object_Header;
with System.Address_To_Access_Conversions;
with System.Storage_Elements;

package body Hd5_Spot.Groups is

   package U8_Overlay is
     new System.Address_To_Access_Conversions (Unsigned_8);

   use Hd5_Spot.Stream_File;
   use type Dataset.Chunk_Index_Kind;

   Name_Read : constant := 257;
   --  Bytes fetched per link name: longest accepted name plus NUL.

   function Valid_Sizes (S_Off, S_Len : Natural) return Boolean is
     ((S_Off = 2 or else S_Off = 4 or else S_Off = 8)
      and then (S_Len = 2 or else S_Len = 4 or else S_Len = 8));

   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
         when 2 => 16#FFFF#,
         when 4 => 16#FFFF_FFFF#,
         when others => Unsigned_64'Last)
   with Inline;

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

   --  Read a version-2 object header (OHDR) and its OCHK continuation
   --  blocks into the same normalized v1-shaped image the version-1
   --  path produces. Every chunk checksum is verified. Packed
   --  4-byte message headers (plus the optional 2-byte creation
   --  order) are expanded to the 8-byte aligned form; NIL messages
   --  are dropped and continuations are queued. Over-cap images,
   --  deeper chains, and shared messages are Unsupported.
   procedure Read_Header_V2
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Buf         : out Byte_Buffer;
      Last        : out Natural;
      Error       : out Error_Kind)
   is
      Head  : Byte_Buffer (1 .. 40) := [others => 0];
      Stage : Byte_Buffer (1 .. Buffer_Index (Header_Chunk)) :=
        [others => 0];
      Info  : Object_Header.Prefix_Info;
      Prefix_Len : Natural;
      Total      : Natural;
      Img_Used   : Natural := 0;
      Msg_N      : Natural := 0;
      Q_Addr     : array (1 .. Max_Chain_Blocks) of File_Offset;
      Q_Len      : array (1 .. Max_Chain_Blocks) of Natural;
      Q_N        : Natural := 0;
      Q_I        : Natural := 1;
      E          : Error_Kind;
      Base       : Buffer_Index;

      procedure Walk
        (Start_Pos : Natural;
         End_Pos   : Natural;
         Corder    : Boolean)
      is
         P    : Buffer_Index := Buffer_Index (Start_Pos);
         Done : Boolean;
         Msg  : Object_Header.V2_Message;
         WE   : Error_Kind;
      begin
         loop
            Object_Header.Next_V2_Message
              (Stage, P, Buffer_Index (End_Pos), Corder,
               Done, Msg, WE);
            if WE /= None then
               Error := WE;
               return;
            end if;
            exit when Done;

            if Msg.M_Type = Msg_Continuation then
               if Msg.Size < S_Off + S_Len then
                  Error := Bad_Offset;
                  return;
               end if;
               declare
                  Off : constant Unsigned_64 :=
                    Get_Offset_LE (Stage, Msg.Data_At, S_Off);
                  Len : constant Unsigned_64 :=
                    Get_Offset_LE
                      (Stage, Msg.Data_At + Buffer_Index (S_Off), S_Len);
               begin
                  if Len = 0 then
                     null;
                  elsif Off = Undefined_Offset (S_Off)
                    or else Off > Unsigned_64'Last - Len
                  then
                     Error := Bad_Offset;
                     return;
                  elsif Len > Unsigned_64 (Header_Chunk) then
                     Error := Unsupported;
                     return;
                  elsif Q_N = Max_Chain_Blocks then
                     Error := Unsupported;
                     return;
                  else
                     Q_N := Q_N + 1;
                     Q_Addr (Q_N) := Off;
                     Q_Len (Q_N) := Natural (Len);
                  end if;
               end;
            elsif Msg.M_Type = 0 then
               null;
            else
               if (Msg.Flags and 16#02#) /= 0 then
                  --  Shared message: the body is a location, not the
                  --  message itself.
                  Error := Unsupported;
                  return;
               end if;
               declare
                  Adv : constant Integer :=
                    8 + Integer (Msg.Size)
                    + ((-(Integer (Msg.Size))) mod 8);
                  Img_At : constant Buffer_Index :=
                    Base + Buffer_Index (16 + Img_Used);
               begin
                  if Msg_N = 64
                    or else Img_Used + Adv > Buf'Length - 16
                  then
                     Error := Unsupported;
                     return;
                  end if;
                  Buf (Img_At) := Unsigned_8 (Msg.M_Type and 16#FF#);
                  Buf (Img_At + 1) := 0;
                  Buf (Img_At + 2) := Unsigned_8 (Msg.Size mod 256);
                  Buf (Img_At + 3) := Unsigned_8 (Msg.Size / 256);
                  Buf (Img_At + 4) := Msg.Flags;
                  Buf (Img_At + 5) := 0;
                  Buf (Img_At + 6) := 0;
                  Buf (Img_At + 7) := 0;
                  for I in 1 .. Msg.Size loop
                     Buf (Img_At + Buffer_Index (7 + I)) :=
                       Stage (Msg.Data_At + Buffer_Index (I) - 1);
                  end loop;
                  for I in Msg.Size + 1 .. Adv - 8 loop
                     Buf (Img_At + Buffer_Index (7 + I)) := 0;
                  end loop;
                  Img_Used := Img_Used + Adv;
                  Msg_N := Msg_N + 1;
               end;
            end if;
            P := Msg.Next;
            exit when P > Buffer_Index (End_Pos);
         end loop;
      end Walk;

   begin
      Last := Natural (Buf'First) - 1;
      Error := Io_Error;
      if Buf'Length < 24 then
         Error := Bad_Offset;
         return;
      end if;
      if not Valid_Sizes (S_Off, S_Len) then
         Error := Bad_Offset;
         return;
      end if;
      for I in Buf'Range loop
         Buf (I) := 0;
      end loop;
      Base := Buf'First;

      --  First eight bytes: signature, version, flags. The optional
      --  prefix fields follow, so the exact prefix length is known
      --  before the rest is read.
      Read_Exact (H, Header_Addr, Head (1 .. 8), 8, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Head (1 .. 4) /= Object_Header.Header_Magic then
         Error := Bad_Signature;
         return;
      end if;
      if Head (5) /= 2 then
         Error := Bad_Version;
         return;
      end if;
      declare
         F     : constant Unsigned_8 := Head (6);
         Width : constant Natural :=
           (case F and 3 is
               when 0 => 1,
               when 1 => 2,
               when 2 => 4,
               when others => 8);
         PL    : constant Natural :=
           6
           + (if (F and 16#20#) /= 0 then 16 else 0)
           + (if (F and 16#10#) /= 0 then 4 else 0)
           + Width;
      begin
         if PL > Head'Length then
            Error := Unsupported;
            return;
         end if;
         if PL > 8 then
            Read_Exact
              (H, Header_Addr + File_Offset (8),
               Head (9 .. Buffer_Index (PL)), PL - 8, E);
            if E /= None then
               Error := E;
               return;
            end if;
         end if;
         Object_Header.Parse_V2_Prefix
           (Head (1 .. Buffer_Index (PL)), Head'First, Info, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Prefix_Len := PL;
      end;

      Total := Info.Total_Length;
      if Total < Prefix_Len + 4 or else Total > Header_Chunk then
         Error := Unsupported;
         return;
      end if;
      for I in 1 .. Prefix_Len loop
         Stage (Buffer_Index (I)) := Head (Buffer_Index (I));
      end loop;
      Read_Exact
        (H, Header_Addr + File_Offset (Prefix_Len),
         Stage (Buffer_Index (Prefix_Len + 1) .. Buffer_Index (Total)),
         Total - Prefix_Len, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if not Object_Header.Checksum_OK (Stage, Stage'First, Total) then
         Error := Bad_Checksum;
         return;
      end if;
      Error := None;
      Walk (Prefix_Len + 1, Total - 4, Info.Has_Creation_Order);
      if Error /= None then
         return;
      end if;

      while Q_I <= Q_N loop
         declare
            Len : constant Natural := Q_Len (Q_I);
         begin
            if Len < 8 then
               Error := Bad_Offset;
               return;
            elsif Len > Header_Chunk then
               Error := Unsupported;
               return;
            end if;
            Read_Exact
              (H, Q_Addr (Q_I), Stage (1 .. Buffer_Index (Len)), Len, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Stage (1 .. 4) /= Object_Header.Chunk_Magic then
               Error := Bad_Signature;
               return;
            end if;
            if not Object_Header.Checksum_OK
              (Stage, Stage'First, Len)
            then
               Error := Bad_Checksum;
               return;
            end if;
            Error := None;
            Walk (5, Len - 4, Info.Has_Creation_Order);
            if Error /= None then
               return;
            end if;
         end;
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
   end Read_Header_V2;

   --  Read one version-1 object header plus any continuation blocks
   --  into a single normalized image: a fake v1 prefix (version 1,
   --  message count, message-area size) then 8-byte aligned
   --  messages, continuation messages consumed. Version-1 and
   --  version-2 headers are both accepted; over-cap images and deeper
   --  chains are Unsupported; short reads are Io_Error.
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
            --  The first four bytes distinguish the two header
            --  versions: 1 (v1) or "OHDR" (v2). Read only eight
            --  bytes first so a tiny v2 header near EOF is not
            --  over-read.
            Read_Exact (H, Cur_Addr, Prefix (1 .. 8), 8, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Prefix (1 .. 4) = Object_Header.Header_Magic then
               Read_Header_V2
                 (H, Header_Addr, S_Off, S_Len, Buf, Last, Error);
               return;
            end if;
            Read_Exact (H, Cur_Addr + 8, Prefix (9 .. 16), 8, E);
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

   procedure Link_Storage
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Has_Info    : out Boolean;
      Dense       : out Boolean;
      Heap_Addr   : out File_Offset;
      Btree_Addr  : out File_Offset;
      Error       : out Error_Kind)
   is
      Hdr_Buf  : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Last : Natural;
      Heap     : Unsigned_64;
      Btree    : Unsigned_64;
      Compact  : Boolean;
      E        : Error_Kind;
   begin
      Has_Info := False;
      Dense := False;
      Heap_Addr := 0;
      Btree_Addr := 0;
      Error := Bad_Layout;
      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hd5_Spot.Links.Dense_Info
        (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
         S_Off, S_Len, Has_Info, Compact, Heap, Btree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Has_Info then
         Dense := not Compact;
         Heap_Addr := File_Offset (Heap);
         Btree_Addr := File_Offset (Btree);
      end if;
      Error := None;
   end Link_Storage;

   procedure Open_Links
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      C           : out Link_Cursor;
      Dense       : out Boolean;
      Total       : out Unsigned_64;
      Error       : out Error_Kind)
   is
      Has_Info : Boolean;
      Heap     : File_Offset;
      Btree    : File_Offset;
      E        : Error_Kind;
   begin
      Dense := False;
      Total := 0;
      Link_Storage
        (H, Header_Addr, S_Off, S_Len, Has_Info, Dense, Heap, Btree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if not Dense then
         Error := None;
         return;
      end if;
      Hd5_Spot.Dense.Open_Links
        (H, Heap, Btree, S_Off, S_Len, C.D, Total, E);
      Error := E;
   end Open_Links;

   procedure Next_Link
     (H      : Handle;
      C      : in out Link_Cursor;
      Name   : out String;
      Len    : out Natural;
      Target : out File_Offset;
      Error  : out Error_Kind)
   is
   begin
      Hd5_Spot.Dense.Next_Link (H, C.D, Name, Len, Target, Error);
   end Next_Link;

   procedure Attr_Storage
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Dense       : out Boolean;
      Heap_Addr   : out File_Offset;
      Btree_Addr  : out File_Offset;
      Error       : out Error_Kind)
   is
      Hdr_Buf  : Byte_Buffer (1 .. Buffer_Index (Header_Chunk));
      Hdr_Last : Natural;
      Has_Info : Boolean;
      Heap     : Unsigned_64;
      Btree    : Unsigned_64;
      E        : Error_Kind;
   begin
      Dense := False;
      Heap_Addr := 0;
      Btree_Addr := 0;
      Error := Bad_Layout;
      if not Valid_Sizes (S_Off, S_Len) then
         return;
      end if;
      Read_Header (H, Header_Addr, S_Off, S_Len, Hdr_Buf, Hdr_Last, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hd5_Spot.Attributes.Dense_Info
        (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
         S_Off, S_Len, Has_Info, Dense, Heap, Btree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Dense then
         Heap_Addr := File_Offset (Heap);
         Btree_Addr := File_Offset (Btree);
      end if;
      Error := None;
   end Attr_Storage;

   procedure Open_Attributes
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      C           : out Attr_Cursor;
      Dense       : out Boolean;
      Total       : out Unsigned_64;
      Error       : out Error_Kind)
   is
      Heap  : File_Offset;
      Btree : File_Offset;
      E     : Error_Kind;
   begin
      Dense := False;
      Total := 0;
      Attr_Storage (H, Header_Addr, S_Off, S_Len, Dense, Heap, Btree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if not Dense then
         Error := None;
         return;
      end if;
      Hd5_Spot.Dense.Open_Attributes
        (H, Heap, Btree, S_Off, S_Len, C.D, Total, E);
      Error := E;
   end Open_Attributes;

   procedure Next_Attribute
     (H    : Handle;
      C    : in out Attr_Cursor;
      Name : out String;
      Len  : out Natural;
      Error : out Error_Kind)
   is
   begin
      Hd5_Spot.Dense.Next_Attribute (H, C.D, Name, Len, Error);
   end Next_Attribute;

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
      L_Arr    : Hd5_Spot.Links.Link_Array;
      L_Count  : Natural;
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
         --  New-style groups advertise compact links through Link
         --  Info; old-style groups carry a Symbol Table message.
         --  Anything else (including dense link storage) refuses.
         if Object_Header.Has_Message
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last),
            Hdr_Buf'First, Msg_Link_Info)
         then
            declare
               Has_Info : Boolean;
               Compact  : Boolean;
               Heap     : Unsigned_64;
               Btree    : Unsigned_64;
               IE       : Error_Kind;
            begin
               Hd5_Spot.Links.Dense_Info
                 (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
                  S_Off, S_Len, Has_Info, Compact, Heap, Btree, IE);
               if IE /= None then
                  Error := IE;
                  return;
               end if;
               if not Compact then
                  declare
                     C   : Hd5_Spot.Dense.Link_Cursor;
                     Tot : Unsigned_64;
                     Nm  : String (1 .. Max_Name_Len);
                     NL  : Natural;
                     Tgt : File_Offset;
                     DE  : Error_Kind;
                  begin
                     Hd5_Spot.Dense.Open_Links
                       (H, File_Offset (Heap), File_Offset (Btree),
                        S_Off, S_Len, C, Tot, DE);
                     if DE /= None then
                        Error := DE;
                        return;
                     end if;
                     if Tot > Unsigned_64 (Max_Links) then
                        Error := Unsupported;
                        return;
                     end if;
                     for K in 1 .. Natural (Tot) loop
                        Hd5_Spot.Dense.Next_Link
                          (H, C, Nm, NL, Tgt, DE);
                        if DE /= None then
                           Error := DE;
                           return;
                        end if;
                        Links (K).Len := NL;
                        Links (K).Header_Addr := Tgt;
                        for Cc in 1 .. NL loop
                           Links (K).Name (Cc) := Nm (Cc);
                        end loop;
                     end loop;
                     Count := Natural (Tot);
                     Error := None;
                     return;
                  end;
               end if;
            end;
            Hd5_Spot.Links.List_Compact
              (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
               S_Off, S_Len, L_Arr, L_Count, E);
            if E /= None then
               Error := E;
               return;
            end if;
            for I in 1 .. L_Count loop
               Links (I).Len := L_Arr (I).Len;
               Links (I).Header_Addr := L_Arr (I).Target;
               for C in 1 .. L_Arr (I).Len loop
                  Links (I).Name (C) := L_Arr (I).Name (C);
               end loop;
            end loop;
            Count := L_Count;
            Error := None;
            return;
         elsif not Object_Header.Has_Message
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last),
            Hdr_Buf'First, Msg_Symbol_Table)
         then
            Error := Unsupported;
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

   procedure Find_Link_Any
     (H           : Handle;
      Header_Addr : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Name        : String;
      Target      : out File_Offset;
      Error       : out Error_Kind)
   is
      Has_Info : Boolean;
      Dense    : Boolean;
      Heap     : Unsigned_64;
      Btree    : Unsigned_64;
      E        : Error_Kind;
   begin
      Target := 0;
      Link_Storage
        (H, Header_Addr, S_Off, S_Len, Has_Info, Dense, Heap, Btree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Dense then
         Hd5_Spot.Dense.Find_Link
           (H, File_Offset (Heap), File_Offset (Btree),
            S_Off, S_Len, Name, Target, E);
         Error := E;
         return;
      end if;

      declare
         L_Arr : Link_Array;
         L_Num : Natural;
      begin
         List_Group
           (H, Header_Addr, S_Off, S_Len, L_Arr, L_Num, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Error := Not_Found;
         for L in 1 .. L_Num loop
            if L_Arr (L).Len = Name'Length
              and then L_Arr (L).Name (1 .. L_Arr (L).Len) = Name
            then
               Target := L_Arr (L).Header_Addr;
               Error := None;
               return;
            end if;
         end loop;
      end;
   end Find_Link_Any;

   procedure Resolve_Path
     (H           : Handle;
      Root_Addr   : File_Offset;
      S_Off       : Natural;
      S_Len       : Natural;
      Path        : String;
      Header_Addr : out File_Offset;
      Error       : out Error_Kind)
   is
      E     : Error_Kind;
      Cur   : File_Offset := Root_Addr;
      Start : Positive := Path'First;
      Stop  : Natural;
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
         declare
            Next_Addr : File_Offset;
         begin
            Find_Link_Any
              (H, Cur, S_Off, S_Len, Path (Start .. Stop - 1),
               Next_Addr, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Cur := Next_Addr;
         end;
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
      declare
         Has_Info : Boolean;
         Dense    : Boolean;
         Heap     : Unsigned_64;
         Btree    : Unsigned_64;
         IE       : Error_Kind;
      begin
         Hd5_Spot.Attributes.Dense_Info
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
            S_Off, S_Len, Has_Info, Dense, Heap, Btree, IE);
         if IE /= None then
            Error := IE;
            return;
         end if;
         if Dense then
            declare
               C   : Hd5_Spot.Dense.Attr_Cursor;
               Tot : Unsigned_64;
               Nm  : String (1 .. Attributes.Max_Attr_Name);
               NL  : Natural;
               DE  : Error_Kind;
            begin
               Hd5_Spot.Dense.Open_Attributes
                 (H, File_Offset (Heap), File_Offset (Btree),
                  S_Off, S_Len, C, Tot, DE);
               if DE /= None then
                  Error := DE;
                  return;
               end if;
               if Tot > Unsigned_64 (Attributes.Max_Attrs) then
                  Error := Unsupported;
                  return;
               end if;
               for K in 1 .. Natural (Tot) loop
                  Hd5_Spot.Dense.Next_Attribute
                    (H, C, Nm, NL, DE);
                  if DE /= None then
                     Error := DE;
                     return;
                  end if;
                  Attrs (K) := (Len => NL, Text => [others => 0]);
                  for Cc in 1 .. NL loop
                     Attrs (K).Text (Buffer_Index (Cc)) :=
                       Character'Pos (Nm (Cc));
                  end loop;
               end loop;
               Count := Natural (Tot);
               Error := None;
               return;
            end;
         end if;
      end;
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
      declare
         Has_Info : Boolean;
         Dense    : Boolean;
         Heap     : Unsigned_64;
         Btree    : Unsigned_64;
         IE       : Error_Kind;
      begin
         Hd5_Spot.Attributes.Dense_Info
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
            S_Off, S_Len, Has_Info, Dense, Heap, Btree, IE);
         if IE /= None then
            Error := IE;
            return;
         end if;
         if Dense then
            declare
               Obj   : Byte_Buffer
                 (1 .. Buffer_Index (Attributes.Max_Attr_Msg));
               OL    : Natural;
               Found : Boolean;
               DE    : Error_Kind;
               Cl    : Unsigned_8;
               ES    : Positive;
               DP    : Buffer_Index;
               DL    : Natural;
            begin
               Hd5_Spot.Dense.Find_Attribute
                 (H, File_Offset (Heap), File_Offset (Btree),
                  S_Off, S_Len, Name, Obj, OL, Found, DE);
               if DE /= None then
                  Error := DE;
                  return;
               end if;
               if not Found then
                  Error := Not_Found;
                  return;
               end if;
               Attributes.Attr_Value_At
                 (Obj, 1, OL, Cl, ES, DP, DL, DE);
               if DE /= None then
                  Error := DE;
                  return;
               end if;
               Size := Unsigned_64 (DL);
               Error := None;
               return;
            end;
         end if;
      end;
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
      declare
         Has_Info : Boolean;
         Dense    : Boolean;
         Heap     : Unsigned_64;
         Btree    : Unsigned_64;
         IE       : Error_Kind;
      begin
         Hd5_Spot.Attributes.Dense_Info
           (Hdr_Buf (Hdr_Buf'First .. Hdr_Last), Hdr_Buf'First,
            S_Off, S_Len, Has_Info, Dense, Heap, Btree, IE);
         if IE /= None then
            Error := IE;
            return;
         end if;
         if Dense then
            declare
               Obj   : Byte_Buffer
                 (1 .. Buffer_Index (Attributes.Max_Attr_Msg));
               OL    : Natural;
               Found : Boolean;
               DE    : Error_Kind;
               Cl    : Unsigned_8;
               ES    : Positive;
               DP    : Buffer_Index;
               DL    : Natural;
            begin
               Hd5_Spot.Dense.Find_Attribute
                 (H, File_Offset (Heap), File_Offset (Btree),
                  S_Off, S_Len, Name, Obj, OL, Found, DE);
               if DE /= None then
                  Error := DE;
                  return;
               end if;
               if not Found then
                  Error := Not_Found;
                  return;
               end if;
               Attributes.Attr_Value_At
                 (Obj, 1, OL, Cl, ES, DP, DL, DE);
               if DE /= None then
                  Error := DE;
                  return;
               end if;
               if DL > Value'Length then
                  Error := No_Space;
                  return;
               end if;
               for I in 1 .. DL loop
                  Value (Value'First + (I - 1)) := Obj (DP + (I - 1));
               end loop;
               Len := DL;
               Error := None;
               return;
            end;
         end if;
      end;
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
      S_Len : Natural;
      Plan  : out Dataset.Chunk_Plan;
      Error : out Error_Kind)
   is
      Node : Byte_Buffer (1 .. 8_192) := [others => 0];
      FA_Hdr : Byte_Buffer (1 .. Fixed_Array.Max_Header_Bytes) :=
        [others => 0];
      FA_Blk : Byte_Buffer (1 .. Buffer_Index (Fixed_Array.Max_Block_Bytes)) :=
        [others => 0];
      FA_Info : Fixed_Array.Header_Info;
      FA_HB : Natural;
      FA_BB : Natural;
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
      if not Valid_Sizes (S_Off, S_Len) then
         Error := Bad_Version;
         return;
      end if;
      if View.Rank not in 1 .. Dataset.Max_Dims
        or else View.Data_Size = 0
      then
         Error := Unsupported;
         return;
      end if;

      if View.Chunk_Index = Dataset.Index_Single then
         if View.Chunk_Count /= 1
           or else View.Index_Addr = Undefined_Offset (S_Off)
           or else View.Data_Size /= View.Chunk_Bytes
         then
            Error := Unsupported;
            return;
         end if;
         if View.Is_Filtered then
            if View.Single_Stored = 0
              or else Unsigned_64 (View.Single_Stored)
                > Unsigned_64 (Max_Stored_Chunk)
            then
               Error := Bad_Layout;
               return;
            end if;
         elsif Unsigned_64 (View.Single_Stored) /= View.Chunk_Bytes then
            Error := Bad_Layout;
            return;
         end if;
         Plan.Entries (1) :=
           (Origin      => [others => 0],
            Addr        => View.Index_Addr,
            Stored_Size => View.Single_Stored);
         Plan.Count := 1;
         Plan.Chunk_Bytes := View.Chunk_Bytes;
         Error := None;
         return;
      elsif View.Chunk_Index = Dataset.Index_Fixed_Array then
         FA_HB := Fixed_Array.Header_Bytes (S_Off, S_Len);
         if FA_HB > FA_Hdr'Length then
            Error := Unsupported;
            return;
         end if;
         Stream_File.Read_At
           (H, View.Index_Addr, FA_Hdr (1 .. Buffer_Index (FA_HB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         Fixed_Array.Parse_Header
           (FA_Hdr (1 .. Buffer_Index (FA_HB)), FA_Hdr'First,
            S_Off, S_Len, FA_Info, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if FA_Info.Client /= (if View.Is_Filtered then 1 else 0) then
            Error := Unsupported;
            return;
         end if;
         if FA_Info.Max_Entries /= View.Chunk_Count then
            Error := Unsupported;
            return;
         end if;
         FA_BB := Fixed_Array.Block_Bytes
           (S_Off, FA_Info.Max_Entries, FA_Info.Entry_Size);
         if FA_BB > Fixed_Array.Max_Block_Bytes
           or else FA_BB > FA_Blk'Length
         then
            Error := Unsupported;
            return;
         end if;
         Stream_File.Read_At
           (H, FA_Info.Data_Addr, FA_Blk (1 .. Buffer_Index (FA_BB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         Fixed_Array.Parse_Block
           (FA_Blk (1 .. Buffer_Index (FA_BB)), FA_Blk'First,
            S_Off, View.Layout_Version, FA_Info, View, Plan, E);
         Error := E;
         return;
      elsif View.Chunk_Index /= Dataset.Index_V1_Btree then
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
      --  A rank-1 single-entry node needs only 60 bytes; the 64-byte
      --  probe already covers it, so the exact read is optional.
      Need := 24 + Used * (Key_Size + S_Off) + 4;
      if Need > Node'Length then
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

   --  One chunked value: gather each chunk row-major from the
   --  caller's buffer (rows are contiguous in the last dimension),
   --  optionally apply the filter pipeline, and either measure the
   --  stored size (To_File = False) or write it at the planned
   --  address (To_File = True). Tmp holds the logical chunk (1 MiB
   --  cap); Filt holds the stored form (Max_Stored_Chunk).
   procedure Chunk_Value
     (H           : Handle;
      Src         : System.Address;
      Rank        : Natural;
      Dims        : Dataset.Dim_Array;
      Chunk_Dims  : Dataset.Dim_Array;
      Elem_Size   : Natural;
      Chunk_Count : Natural;
      Chunk_Bytes : Natural;
      Filter      : Hd5_Spot.Writer.Filter_Kind;
      Level       : Natural;
      Addrs       : Hd5_Spot.Writer.Chunk_Offset_Array;
      Stored      : out Hd5_Spot.Writer.Chunk_Size_Array;
      To_File     : Boolean;
      Tmp         : in out Byte_Buffer;
      Filt        : in out Byte_Buffer;
      Error       : out Error_Kind)
   is
      use Hd5_Spot.Writer;
      use System.Storage_Elements;
      Stride : Dataset.Dim_Array := [others => 1];
      Origin : Dataset.Dim_Array := [others => 0];
      Pos    : Dataset.Dim_Array := [others => 0];
      Row_Len : Natural;
      Rows    : Natural;
      Off     : Unsigned_64;
      Base    : Unsigned_64;
      E2      : Error_Kind;
      St      : Natural;
   begin
      Stored := [others => 0];
      Error := Bad_Layout;
      if Rank not in 1 .. Dataset.Max_Dims
        or else Elem_Size not in 1 | 2 | 4 | 8
        or else Chunk_Count not in 1 .. Hd5_Spot.Writer.Max_Write_Chunks
        or else Chunk_Bytes not in 1 .. Max_Read_Chunk
        or else Chunk_Bytes > Tmp'Length
      then
         return;
      end if;
      if Level > 9
        or else (Filter /= Hd5_Spot.Writer.Filter_None
                 and then Filt'Length < Max_Stored_Chunk)
      then
         return;
      end if;
      if Chunk_Dims (Rank) = 0
        or else Chunk_Dims (Rank) > Unsigned_64 (Natural'Last / Elem_Size)
      then
         return;
      end if;
      Row_Len := Natural (Chunk_Dims (Rank)) * Elem_Size;
      if Row_Len = 0 or else Chunk_Bytes mod Row_Len /= 0 then
         return;
      end if;
      Rows := Chunk_Bytes / Row_Len;

      --  Row-major strides in elements (last dimension contiguous).
      Stride (Rank) := 1;
      for D in reverse 1 .. Rank - 1 loop
         Stride (D) := Stride (D + 1) * Dims (D + 1);
      end loop;

      for C in 0 .. Chunk_Count - 1 loop
         Pos := [others => 0];
         for R in 0 .. Rows - 1 loop
            Off := Origin (Rank);
            for D in 1 .. Rank - 1 loop
               Off := Off + (Origin (D) + Pos (D)) * Stride (D);
            end loop;
            if Off > Unsigned_64'Last / Unsigned_64 (Elem_Size) then
               Error := Bad_Offset;
               return;
            end if;
            Base := Off * Unsigned_64 (Elem_Size);
            if Base > Unsigned_64'Last
              - Unsigned_64 (Natural (R) * Row_Len)
              - Unsigned_64 (Row_Len)
            then
               Error := Bad_Offset;
               return;
            end if;
            for B in 0 .. Row_Len - 1 loop
               Tmp (Buffer_Index (Natural (R) * Row_Len + B + 1)) :=
                 U8_Overlay.To_Pointer
                   (Src + Storage_Offset (Base + Unsigned_64 (B))).all;
            end loop;
            --  Next row: last non-final dimension increments fastest.
            declare
               D : Natural := Rank - 1;
            begin
               while D >= 1 loop
                  Pos (D) := Pos (D) + 1;
                  if Pos (D) < Chunk_Dims (D) then
                     exit;
                  end if;
                  Pos (D) := 0;
                  D := D - 1;
               end loop;
            end;
         end loop;

         if Filter = Hd5_Spot.Writer.Filter_None then
            St := Chunk_Bytes;
         else
            Hd5_Spot.Filters.Compress_Chunk
              (Tmp, Chunk_Bytes, Filt, St,
               Filter = Hd5_Spot.Writer.Filter_Shuffle
                 or else Filter = Hd5_Spot.Writer.Filter_Shuffle_Deflate,
               Filter = Hd5_Spot.Writer.Filter_Deflate
                 or else Filter = Hd5_Spot.Writer.Filter_Shuffle_Deflate,
               Elem_Size, Level, E2);
            if E2 /= None then
               Error := E2;
               return;
            end if;
            if St = 0 or else St > Max_Stored_Chunk then
               Error := Bad_Layout;
               return;
            end if;
         end if;
         if C + 1 > Hd5_Spot.Writer.Max_Write_Chunks then
            Error := Bad_Layout;
            return;
         end if;
         Stored (C + 1) := St;

         if To_File then
            if Filter = Hd5_Spot.Writer.Filter_None then
               Stream_File.Write_At
                 (H, Addrs (C + 1),
                  Tmp (Tmp'First .. Tmp'First + Chunk_Bytes - 1), E2);
            else
               if Filt'First + Buffer_Index (St) - 1 > Filt'Last then
                  Error := Bad_Layout;
                  return;
               end if;
               Stream_File.Write_At
                 (H, Addrs (C + 1),
                  Filt (Filt'First .. Filt'First + St - 1), E2);
            end if;
            if E2 /= None then
               Error := E2;
               return;
            end if;
         end if;

         --  Next chunk: row-major odometer over the chunk grid.
         declare
            D : Natural := Rank;
         begin
            loop
               Origin (D) := Origin (D) + Chunk_Dims (D);
               if Origin (D) < Dims (D) then
                  exit;
               end if;
               Origin (D) := 0;
               exit when D = 1;
               D := D - 1;
            end loop;
         end;
      end loop;
      Error := None;
   end Chunk_Value;


   --  Exact-division chunk geometry, used by the measuring pass
   --  before the planner has run. The planner re-validates.
   function Chunk_Geometry
     (Rank       : Natural;
      Dims       : Dataset.Dim_Array;
      Chunk_Dims : Dataset.Dim_Array;
      Elem_Size  : Natural;
      Count      : out Natural;
      Bytes      : out Natural) return Boolean
   is
      CE : Unsigned_64 := 1;
      NC : Unsigned_64 := 1;
   begin
      Count := 0;
      Bytes := 0;
      if Rank not in 1 .. Dataset.Max_Dims
        or else Elem_Size not in 1 | 2 | 4 | 8
      then
         return False;
      end if;
      for D in 1 .. Rank loop
         declare
            CD : constant Unsigned_64 := Chunk_Dims (D);
            DM : constant Unsigned_64 := Dims (D);
         begin
            if CD = 0 or else DM = 0 or else CD > DM
              or else DM mod CD /= 0
            then
               return False;
            end if;
            if CE > Unsigned_64'Last / CD then
               return False;
            end if;
            CE := CE * CD;
            declare
               G : constant Unsigned_64 := DM / CD;
            begin
               if G = 0
                 or else NC > Unsigned_64 (Hd5_Spot.Writer.Max_Write_Chunks) / G
               then
                  return False;
               end if;
               NC := NC * G;
            end;
         end;
      end loop;
      if CE > Unsigned_64'Last / Unsigned_64 (Elem_Size) then
         return False;
      end if;
      declare
         CB : constant Unsigned_64 := CE * Unsigned_64 (Elem_Size);
      begin
         if CB = 0 or else CB > Unsigned_64 (Max_Read_Chunk)
           or else NC not in 1 .. Unsigned_64 (Hd5_Spot.Writer.Max_Write_Chunks)
         then
            return False;
         end if;
         Count := Natural (NC);
         Bytes := Natural (CB);
      end;
      return True;
   end Chunk_Geometry;

   procedure Create_Multi_File
     (File_Path  : String;
      N_Groups   : Natural;
      Groups     : Group_Name_Array;
      N_Datasets : Natural;
      Datasets   : Dataset_Spec_Array;
      N_Attrs    : Natural;
      Attrs      : Attr_Spec_Array;
      Error      : out Error_Kind)
   is
      use Hd5_Spot.Writer;
      use System.Storage_Elements;
      use type System.Address;
      WGroups : Group_In_Array;
      WDatasets : Dataset_In_Array;
      WAttrs  : Attr_In_Array;
      Layout  : Multi_Layout;
      Img     : Byte_Buffer (1 .. Buffer_Index (Max_Write_Meta));
      Last    : Natural := 0;
      H       : Stream_File.Handle := Stream_File.Handle'First;
      E       : Error_Kind;
      Tmp     : Byte_Buffer (1 .. Buffer_Index (Max_Read_Chunk));
      Filt    : Byte_Buffer (1 .. Buffer_Index (Max_Stored_Chunk));
      Store   : Hd5_Spot.Writer.Chunk_Store_Array :=
        [others => [others => 0]];
      Meas    : Hd5_Spot.Writer.Chunk_Size_Array := [others => 0];
   begin
      Error := Bad_Layout;
      if File_Path'Length = 0 then
         return;
      end if;
      if N_Groups > Max_Write_Groups
        or else N_Datasets > Max_Write_Datasets
        or else N_Attrs > Max_Write_Attrs
      then
         Error := Unsupported;
         return;
      end if;
      if N_Groups = 0 and then N_Datasets = 0 then
         return;
      end if;
      for I in 1 .. Max_Write_Groups loop
         WGroups (I) := (Len => 0, Text => [others => 0]);
         exit when I > N_Groups;
         if Groups (I).Len = 0 or else Groups (I).Len > 256 then
            return;
         end if;
         WGroups (I).Len := Groups (I).Len;
         for B in 1 .. 256 loop
            exit when B > Groups (I).Len;
            if Groups (I).Text (B) = Character'Val (0) then
               return;
            end if;
            WGroups (I).Text (B) :=
              Unsigned_8 (Character'Pos (Groups (I).Text (B)));
         end loop;
      end loop;
      for I in 1 .. Max_Write_Datasets loop
         WDatasets (I) :=
           (Path_Len => 0, Path => [others => 0],
            Rank => 0, Dims => [others => 0],
            D_Class => 16#FF#, D_Flags => 0, D_Size => 0,
            Data_Len => 0, Chunk_Rank => 0,
            Chunk_Dims => [others => 0],
            Chunk_Filter => Filter_None, Chunk_Level => 0);
         exit when I > N_Datasets;
         if Datasets (I).Path_Len = 0
           or else Datasets (I).Path_Len > 256
         then
            return;
         end if;
         if Datasets (I).Rank not in 1 .. Dataset.Max_Dims then
            return;
         end if;
         if Datasets (I).Data_Len = 0 then
            return;
         end if;
         if Datasets (I).Data_Len > Unsigned_64 (Max_Read_Chunk) then
            Error := No_Space;
            return;
         end if;
         if Datasets (I).Data_Addr = System.Null_Address then
            Error := Bad_Handle;
            return;
         end if;
         WDatasets (I).Path_Len := Datasets (I).Path_Len;
         for B in 1 .. 256 loop
            exit when B > Datasets (I).Path_Len;
            if Datasets (I).Path (B) = Character'Val (0) then
               Error := Bad_Layout;
               return;
            end if;
            WDatasets (I).Path (B) :=
              Unsigned_8 (Character'Pos (Datasets (I).Path (B)));
         end loop;
         WDatasets (I).Rank := Datasets (I).Rank;
         WDatasets (I).Dims := Datasets (I).Dims;
         WDatasets (I).D_Class := Datasets (I).D_Class;
         WDatasets (I).D_Flags := Datasets (I).D_Flags;
         WDatasets (I).D_Size := Datasets (I).D_Size;
         WDatasets (I).Data_Len := Datasets (I).Data_Len;
         if Datasets (I).Chunk_Rank > Dataset.Max_Dims then
            Error := Bad_Layout;
            return;
         end if;
         WDatasets (I).Chunk_Rank := Datasets (I).Chunk_Rank;
         WDatasets (I).Chunk_Dims := Datasets (I).Chunk_Dims;
         if Datasets (I).Chunk_Level > 9 then
            Error := Bad_Layout;
            return;
         end if;
         WDatasets (I).Chunk_Filter := Datasets (I).Chunk_Filter;
         WDatasets (I).Chunk_Level := Datasets (I).Chunk_Level;
      end loop;

      for A in 1 .. Max_Write_Attrs loop
         WAttrs (A) :=
           (Target_Len => 0, Target => [others => 0],
            Name_Len => 0, Name => [others => 0],
            D_Class => 16#FF#, D_Flags => 0, D_Size => 0,
            Data_Len => 0, Data => [others => 0]);
         exit when A > N_Attrs;
         if Attrs (A).Target_Len > 256
           or else Attrs (A).Name_Len not in 1 .. 255
           or else Attrs (A).D_Size not in 1 .. Max_Write_Attr_Data
         then
            return;
         end if;
         WAttrs (A).Target_Len := Attrs (A).Target_Len;
         for B in 1 .. 256 loop
            exit when B > Attrs (A).Target_Len;
            if Attrs (A).Target (B) = Character'Val (0) then
               return;
            end if;
            WAttrs (A).Target (B) :=
              Unsigned_8 (Character'Pos (Attrs (A).Target (B)));
         end loop;
         WAttrs (A).Name_Len := Attrs (A).Name_Len;
         for B in 1 .. 256 loop
            exit when B > Attrs (A).Name_Len;
            if Attrs (A).Name (B) = Character'Val (0) then
               return;
            end if;
            WAttrs (A).Name (B) :=
              Unsigned_8 (Character'Pos (Attrs (A).Name (B)));
         end loop;
         WAttrs (A).D_Class := Attrs (A).D_Class;
         WAttrs (A).D_Flags := Attrs (A).D_Flags;
         WAttrs (A).D_Size := Attrs (A).D_Size;
         WAttrs (A).Data_Len := Attrs (A).D_Size;
         for B in 1 .. Attrs (A).D_Size loop
            WAttrs (A).Data (Buffer_Index (B)) :=
              Attrs (A).Data (Buffer_Index (B));
         end loop;
      end loop;

      --  Measure filtered chunks before planning: B-tree keys carry
      --  stored sizes, so the layout needs them in advance. Values
      --  are gathered from the caller buffer twice (measure, write);
      --  compression is deterministic for the same level.
      for D in 1 .. Max_Write_Datasets loop
         exit when D > N_Datasets;
         if Datasets (D).Chunk_Filter /= Filter_None then
            if Datasets (D).Chunk_Rank = 0 then
               Error := Bad_Layout;
               return;
            end if;
            declare
               Cnt : Natural;
               CB  : Natural;
            begin
               if not Chunk_Geometry
                 (Datasets (D).Rank, Datasets (D).Dims,
                  Datasets (D).Chunk_Dims, Datasets (D).D_Size,
                  Cnt, CB)
               then
                  Error := Bad_Layout;
                  return;
               end if;
               Chunk_Value
                 (H, Datasets (D).Data_Addr, Datasets (D).Rank,
                  Datasets (D).Dims, Datasets (D).Chunk_Dims,
                  Datasets (D).D_Size, Cnt, CB,
                  Datasets (D).Chunk_Filter, Datasets (D).Chunk_Level,
                  [others => 0], Meas, False, Tmp, Filt, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               Store (D) := Meas;
            end;
         end if;
      end loop;

      Plan_Multi_File
        (N_Groups, WGroups, N_Datasets, WDatasets,
         N_Attrs, WAttrs, Store, Layout, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Layout.Meta_End = 0
        or else Layout.Meta_End > File_Offset (Max_Write_Meta)
      then
         Error := Unsupported;
         return;
      end if;

      Encode_Superblock (Img, Last, Layout.Eof_At,
        Layout.Groups (1).Header_Addr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if File_Offset (Last) /= Layout.Groups (1).Header_Addr then
         Error := Bad_Layout;
         return;
      end if;
      for G in 1 .. Max_Write_Groups loop
         exit when G > Layout.N_Groups;
         Encode_Group_Header_Attrs
           (Img, Last, Layout.Groups (G).Btree_Addr,
            Layout.Groups (G).Heap_Addr,
            Layout.Groups (G).N_Attrs, WAttrs,
            Layout.Groups (G).Attr_Idx, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if File_Offset (Last) /= Layout.Groups (G).Btree_Addr then
            Error := Bad_Layout;
            return;
         end if;
         --  Group B-tree key is the heap offset of the last
         --  (greatest) link in the child SNOD (HDF5 name order;
         --  single-link groups keep 8).
         Encode_Btree_1
           (Img, Last, Layout.Groups (G).Snod_Addr,
            Layout.Groups (G).Links
              (Layout.Groups (G).N_Links).Heap_Off, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if File_Offset (Last) /= Layout.Groups (G).Snod_Addr then
            Error := Bad_Layout;
            return;
         end if;
         Encode_Snod_N
           (Img, Last, Layout.Groups (G).Links,
            Layout.Groups (G).N_Links, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if File_Offset (Last) /= Layout.Groups (G).Heap_Addr then
            Error := Bad_Layout;
            return;
         end if;
         Encode_Heap_Multi
           (Img, Last, Layout.Groups (G).Links,
            Layout.Groups (G).N_Links,
            Layout.Groups (G).Heap_Seg,
            Layout.Groups (G).Heap_Seg_Len, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if G < Layout.N_Groups then
            if File_Offset (Last)
              /= Layout.Groups (G + 1).Header_Addr
            then
               Error := Bad_Layout;
               return;
            end if;
         elsif Layout.N_Datasets > 0 then
            if File_Offset (Last)
              /= Layout.Datasets (1).Header_Addr
            then
               Error := Bad_Layout;
               return;
            end if;
         else
            if File_Offset (Last) /= Layout.Meta_End then
               Error := Bad_Layout;
               return;
            end if;
         end if;
      end loop;
      for D in 1 .. Max_Write_Datasets loop
         exit when D > Layout.N_Datasets;
         declare
            Found : Natural := 0;
         begin
            for S in 1 .. Max_Write_Datasets loop
               exit when S > N_Datasets;
               if Datasets (S).Path_Len
                 = Layout.Datasets (D).Path_Len
               then
                  declare
                     Same : Boolean := True;
                  begin
                     for B in 1 .. 256 loop
                        exit when B > Datasets (S).Path_Len;
                        if Unsigned_8 (Character'Pos
                          (Datasets (S).Path (B)))
                          /= Layout.Datasets (D).Path (B)
                        then
                           Same := False;
                        end if;
                     end loop;
                     if Same then
                        Found := S;
                     end if;
                  end;
               end if;
            end loop;
            if Found = 0 then
               Error := Bad_Layout;
               return;
            end if;
            Encode_Dataset_Header_Attrs
              (Img, Last, Datasets (Found).Rank,
               Datasets (Found).Dims, Datasets (Found).D_Class,
               Datasets (Found).D_Flags, Datasets (Found).D_Size,
               Layout.Datasets (D).Data_Addr,
               Layout.Datasets (D).Data_Size,
               Layout.Datasets (D).Is_Chunked,
               Layout.Datasets (D).Chunk_Dims,
               Layout.Datasets (D).Chunk_Btree_Addr,
               Layout.Datasets (D).Chunk_Filter,
               Layout.Datasets (D).Chunk_Level,
               Layout.Datasets (D).N_Attrs, WAttrs,
               Layout.Datasets (D).Attr_Idx, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if D < Layout.N_Datasets then
               if File_Offset (Last)
                 /= Layout.Datasets (D + 1).Header_Addr
               then
                  Error := Bad_Layout;
                  return;
               end if;
            end if;
         end;
      end loop;

      --  One chunk B-tree leaf per chunked dataset, after every
      --  dataset header and before the payloads.
      for D in 1 .. Layout.N_Datasets loop
         if Layout.Datasets (D).Is_Chunked then
            if File_Offset (Last)
              /= Layout.Datasets (D).Chunk_Btree_Addr
            then
               Error := Bad_Layout;
               return;
            end if;
            Encode_Chunk_Btree
              (Img, Last,
               Layout.Datasets (D).Rank,
               Layout.Datasets (D).Dims,
               Layout.Datasets (D).Chunk_Dims,
               Layout.Datasets (D).Chunk_Count,
               Layout.Datasets (D).Chunk_Stored,
               Layout.Datasets (D).Chunk_Addr,
               Layout.Datasets (D).Elem_Size,
               E);
            if E /= None then
               Error := E;
               return;
            end if;
         end if;
      end loop;
      if File_Offset (Last) /= Layout.Meta_End then
         Error := Bad_Layout;
         return;
      end if;

      Stream_File.Create_Write (File_Path, H, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Stream_File.Write_At
        (H, 0,
         Img (Img'First .. Img'First + Natural (Layout.Meta_End) - 1),
         E);
      if E /= None then
         Stream_File.Close (H);
         Error := E;
         return;
      end if;
      for D in 1 .. Max_Write_Datasets loop
         exit when D > Layout.N_Datasets;
         declare
            Found : Natural := 0;
            Sent  : Unsigned_64 := 0;
         begin
            for S in 1 .. Max_Write_Datasets loop
               exit when S > N_Datasets;
               if Datasets (S).Path_Len
                 = Layout.Datasets (D).Path_Len
               then
                  declare
                     Same : Boolean := True;
                  begin
                     for B in 1 .. 256 loop
                        exit when B > Datasets (S).Path_Len;
                        if Unsigned_8 (Character'Pos
                          (Datasets (S).Path (B)))
                          /= Layout.Datasets (D).Path (B)
                        then
                           Same := False;
                        end if;
                     end loop;
                     if Same then
                        Found := S;
                     end if;
                  end;
               end if;
            end loop;
            if Found = 0 then
               Stream_File.Close (H);
               Error := Bad_Layout;
               return;
            end if;
            if Datasets (Found).Data_Len
              /= Layout.Datasets (D).Data_Size
            then
               Stream_File.Close (H);
               Error := Bad_Layout;
               return;
            end if;
            if Layout.Datasets (D).Is_Chunked then
               Chunk_Value
                 (H, Datasets (Found).Data_Addr,
                  Datasets (Found).Rank, Datasets (Found).Dims,
                  Datasets (Found).Chunk_Dims, Datasets (Found).D_Size,
                  Layout.Datasets (D).Chunk_Count,
                  Layout.Datasets (D).Chunk_Bytes,
                  Layout.Datasets (D).Chunk_Filter,
                  Layout.Datasets (D).Chunk_Level,
                  Layout.Datasets (D).Chunk_Addr, Meas, True,
                  Tmp, Filt, E);
               if E /= None then
                  Stream_File.Close (H);
                  Error := E;
                  return;
               end if;
            else
               while Sent < Datasets (Found).Data_Len loop
                  declare
                     Want : constant Unsigned_64 :=
                       Unsigned_64'Min
                         (Datasets (Found).Data_Len - Sent,
                          Unsigned_64 (Max_Read_Chunk));
                     Got : constant Natural := Natural (Want);
                  begin
                     for I in 1 .. Got loop
                        Tmp (Buffer_Index (I)) :=
                          U8_Overlay.To_Pointer
                            (Datasets (Found).Data_Addr
                             + Storage_Offset (Sent)
                             + Storage_Offset (I - 1)).all;
                     end loop;
                     Stream_File.Write_At
                       (H, Layout.Datasets (D).Data_Addr + Sent,
                        Tmp (Tmp'First .. Tmp'First + Got - 1), E);
                     if E /= None then
                        Stream_File.Close (H);
                        Error := E;
                        return;
                     end if;
                     Sent := Sent + Want;
                  end;
               end loop;
            end if;
         end;
      end loop;
      Stream_File.Close (H);
      Error := None;
   end Create_Multi_File;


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
