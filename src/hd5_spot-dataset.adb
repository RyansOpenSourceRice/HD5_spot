--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hd5_Spot.Dataset is

   --  Variable-width little-endian field (layout v4/v5 dimension
   --  sizes may use 1, 2, 3, 4 ... 8 bytes, not just 1/2/4/8).
   function Get_LE_Var
     (Buf   : Byte_Buffer;
      Pos   : Buffer_Index;
      Width : Natural) return Unsigned_64
   with
     Pre => Width in 1 .. 8
       and then Pos >= Buf'First
       and then Pos + Buffer_Index (Width) - 1 <= Buf'Last
   is
      R : Unsigned_64 := 0;
      P : Buffer_Index := Pos;
   begin
      for I in 0 .. Width - 1 loop
         pragma Loop_Invariant (Natural (P) = Natural (Pos) + I);
         R := R or Shift_Left (Unsigned_64 (Buf (P)), 8 * I);
         exit when I = Width - 1;
         P := P + 1;
      end loop;
      return R;
   end Get_LE_Var;

   --  Second half of Locate, split out so each verification condition
   --  stays small and the prover stays fast. The runtime guard in
   --  Locate discharges this precondition; everything below reasons
   --  only about these inputs.
   procedure Finish_Locate
     (Rank      : Natural;
      Dims      : Dim_Array;
      D_Class   : Unsigned_8;
      D_Size    : Natural;
      D_BE      : Boolean;
      Data_Addr : Unsigned_64;
      View      : out Dataset_View;
      Error     : out Error_Kind)
   with
     Pre => Rank in 1 .. Max_Dims
       and then D_Size /= 0
       and then (D_Class = Class_Fixed_Point
                 or else D_Class = Class_Floating)
   is
      Total    : Unsigned_64 := 1;
      Data_Len : Unsigned_64;
   begin
      View :=
        (Rank        => 0,
         Dims        => [others => 0],
         Total_Elems => 0,
         Datatype    =>
           (Class_Code => 16#FF#, Elem_Size => 1, Big_Endian => True),
         Data_Offset => 0,
         Data_Size   => 0,
         Is_Chunked  => False,
         Chunk_Btree => 0,
         Chunk_Dims  => [others => 0],
         Is_Filtered => False,
         Has_Shuffle => False,
         Has_Deflate => False,
         Chunk_Index => Index_None,
         Index_Addr  => 0,
         Index_Page_Bits => 0,
         Chunk_Count => 0,
         Chunk_Bytes => 0,
         Single_Stored => 0,
         Layout_Version => 0);
      Error := Unsupported;

      if D_BE then
         return;
      end if;

      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Dims (D) = 0
           or else Total > Unsigned_64'Last / Dims (D)
         then
            return;
         end if;
         Total := Total * Dims (D);
      end loop;

      if Total > Unsigned_64'Last / Unsigned_64 (D_Size) then
         return;
      end if;
      Data_Len := Total * Unsigned_64 (D_Size);
      if Data_Len > Unsigned_64'Last - Data_Addr then
         Error := Bad_Offset;
         return;
      end if;

      View :=
        (Rank        => Rank,
         Dims        => Dims,
         Total_Elems => Total,
         Datatype    =>
           (Class_Code => D_Class, Elem_Size => D_Size,
            Big_Endian => False),
         Data_Offset => Data_Addr,
         Data_Size   => Data_Len,
         Is_Chunked  => False,
         Chunk_Btree => 0,
         Chunk_Dims  => [others => 0],
         Is_Filtered => False,
         Has_Shuffle => False,
         Has_Deflate => False,
         Chunk_Index => Index_None,
         Index_Addr  => 0,
         Index_Page_Bits => 0,
         Chunk_Count => 0,
         Chunk_Bytes => 0,
         Single_Stored => 0,
         Layout_Version => 0);
      Error := None;
   end Finish_Locate;

   --  Filter pipeline message body (type 0x000B, version 1):
   --  ver(1) count(1) reserved(6) then per-filter id(2) namelen(2)
   --  flags(2) ncd(2) name(padded to 8) cd(4*ncd, padded to 8).
   --  Only shuffle (2) and deflate (1) in shuffle-then-deflate
   --  order, flags 0/1, empty or standard names, deflate 0..9,
   --  shuffle size equal to the element size.
   procedure Parse_Filter_Pipeline
     (Buf         : Byte_Buffer;
      Msg_Pos     : Buffer_Index;
      Msg_Size    : Natural;
      Elem_Size   : Natural;
      Has_Shuffle : out Boolean;
      Has_Deflate : out Boolean;
      Error       : out Error_Kind)
   is
      NF  : Natural;
      P   : Buffer_Index;
      Left : Natural;
   begin
      Has_Shuffle := False;
      Has_Deflate := False;
      Error := Unsupported;
      if Elem_Size not in 1 | 2 | 4 | 8 then
         return;
      end if;
      if Msg_Size not in 8 .. 120 then
         return;
      end if;
      if Buf (Msg_Pos) = 2 then
         --  Version 2: built-in filters (id < 256) omit the name
         --  length and name fields; each entry is id(2) flags(2)
         --  nvalues(2) then 4-byte client values, unpadded.
         if Msg_Size < 12 then
            return;
         end if;
         NF := Natural (Buf (Msg_Pos + 1));
         if NF not in 1 .. 2 then
            return;
         end if;
         P := Msg_Pos + 2;
         Left := Msg_Size - 2;
         for F in 1 .. 2 loop
            pragma Loop_Invariant (P >= Msg_Pos);
            pragma Loop_Invariant (Left <= 120);
            exit when F > NF;
            if Left < 10 then
               return;
            end if;
            if P + 9 > Buf'Last then
               Error := Truncated;
               return;
            end if;
            declare
               Fid   : constant Unsigned_16 := Get_U16_LE (Buf, P);
               Flags : constant Unsigned_16 := Get_U16_LE (Buf, P + 2);
               NCD   : constant Unsigned_16 := Get_U16_LE (Buf, P + 4);
               CD    : constant Unsigned_32 := Get_U32_LE (Buf, P + 6);
            begin
               if Flags /= 0 and then Flags /= 1 then
                  return;
               end if;
               if Fid /= 1 and then Fid /= 2 then
                  return;
               end if;
               if Fid = 1 and then Has_Deflate then
                  return;
               end if;
               if Fid = 2 and then Has_Shuffle then
                  return;
               end if;
               if Fid = 2 and then Has_Deflate then
                  return;
               end if;
               if NCD /= 1 then
                  return;
               end if;
               if Fid = 1 then
                  if CD > 9 then
                     return;
                  end if;
                  Has_Deflate := True;
               else
                  if Unsigned_64 (CD) /= Unsigned_64 (Elem_Size) then
                     return;
                  end if;
                  Has_Shuffle := True;
               end if;
            end;
            P := P + 10;
            Left := Left - 10;
         end loop;
         if Left /= 0 then
            Has_Shuffle := False;
            Has_Deflate := False;
            return;
         end if;
         if not Has_Shuffle and then not Has_Deflate then
            return;
         end if;
         Error := None;
         return;
      end if;
      if Buf (Msg_Pos) /= 1 then
         return;
      end if;
      NF := Natural (Buf (Msg_Pos + 1));
      if NF not in 1 .. 2 then
         return;
      end if;
      for I in 2 .. 7 loop
         if Buf (Msg_Pos + I) /= 0 then
            return;
         end if;
      end loop;
      P := Msg_Pos + 8;
      Left := Msg_Size - 8;
      for F in 1 .. 2 loop
         pragma Loop_Invariant (P >= Msg_Pos);
         pragma Loop_Invariant (Left <= 120);
         exit when F > NF;
         if Left < 8 then
            return;
         end if;
         if P + 7 > Buf'Last then
            Error := Truncated;
            return;
         end if;
         declare
            Fid     : constant Unsigned_16 := Get_U16_LE (Buf, P);
            NameLen : constant Unsigned_16 := Get_U16_LE (Buf, P + 2);
            Flags   : constant Unsigned_16 := Get_U16_LE (Buf, P + 4);
            NCD     : constant Unsigned_16 := Get_U16_LE (Buf, P + 6);
            NamePad : Natural;
            CD_Pos  : Buffer_Index;
            CD      : Unsigned_32;
         begin
            if Flags /= 0 and then Flags /= 1 then
               return;
            end if;
            if Fid /= 1 and then Fid /= 2 then
               return;
            end if;
            if Fid = 1 and then Has_Deflate then
               return;
            end if;
            if Fid = 2 and then Has_Shuffle then
               return;
            end if;
            if Fid = 2 and then Has_Deflate then
               return;
            end if;
            if NameLen /= 0 and then NameLen /= 8 then
               return;
            end if;
            if NCD /= 1 then
               return;
            end if;
            NamePad := (if NameLen = 0 then 0 else 8);
            if Left < 8 + NamePad + 8 then
               return;
            end if;
            if P + Buffer_Index (8 + NamePad + 7) > Buf'Last then
               Error := Truncated;
               return;
            end if;
            if NameLen = 8 then
               if Fid = 1 then
                  if Buf (P + 8) /= Character'Pos ('d')
                    or else Buf (P + 9) /= Character'Pos ('e')
                    or else Buf (P + 10) /= Character'Pos ('f')
                    or else Buf (P + 11) /= Character'Pos ('l')
                    or else Buf (P + 12) /= Character'Pos ('a')
                    or else Buf (P + 13) /= Character'Pos ('t')
                    or else Buf (P + 14) /= Character'Pos ('e')
                    or else Buf (P + 15) /= 0
                  then
                     return;
                  end if;
               else
                  if Buf (P + 8) /= Character'Pos ('s')
                    or else Buf (P + 9) /= Character'Pos ('h')
                    or else Buf (P + 10) /= Character'Pos ('u')
                    or else Buf (P + 11) /= Character'Pos ('f')
                    or else Buf (P + 12) /= Character'Pos ('f')
                    or else Buf (P + 13) /= Character'Pos ('l')
                    or else Buf (P + 14) /= Character'Pos ('e')
                    or else Buf (P + 15) /= 0
                  then
                     return;
                  end if;
               end if;
            end if;
            CD_Pos := P + Buffer_Index (8 + NamePad);
            CD := Get_U32_LE (Buf, CD_Pos);
            if Fid = 1 then
               if CD > 9 then
                  return;
               end if;
               Has_Deflate := True;
            else
               if Unsigned_64 (CD) /= Unsigned_64 (Elem_Size) then
                  return;
               end if;
               Has_Shuffle := True;
            end if;
            P := CD_Pos + 8;
            Left := Left - (8 + NamePad + 8);
         end;
      end loop;
      if Left /= 0 then
         Has_Shuffle := False;
         Has_Deflate := False;
         return;
      end if;
      if not Has_Shuffle and then not Has_Deflate then
         return;
      end if;
      Error := None;
   end Parse_Filter_Pipeline;

   --  Chunked validation: chunk dims must divide the dataset dims
   --  exactly (no partial edges) with at most Max_Chunks chunks, and
   --  the trailing layout dim must equal the element size. Filtered
   --  chunks (shuffle/deflate) additionally cap the logical chunk at
   --  Max_Read_Chunk for bounded decompression. Shapes needing more
   --  chunks or partial edges refuse here with Unsupported (no I/O,
   --  never a misread).
   procedure Finish_Chunked_Locate
     (Rank       : Natural;
      Dims       : Dim_Array;
      D_Class    : Unsigned_8;
      D_Size     : Natural;
      D_BE       : Boolean;
      Index      : Chunk_Index_Kind;
      Index_Addr : Unsigned_64;
      Page_Bits  : Natural;
      Single_Stored : Unsigned_32;
      Layout_Ver : Natural;
      Dim_Count  : Natural;
      C_Dims     : Dim_Array;
      C_Elem     : Natural;
      F_Filtered : Boolean;
      F_Shuffle  : Boolean;
      F_Deflate  : Boolean;
      View       : out Dataset_View;
      Error      : out Error_Kind)
   is
      Total       : Unsigned_64 := 1;
      Chunk_Elems : Unsigned_64 := 1;
      Num_Chunks  : Unsigned_64 := 1;
      Data_Len    : Unsigned_64;
      Chunk_Bytes : Unsigned_64;
      Stored      : Unsigned_32 := Single_Stored;
   begin
      View :=
        (Rank        => 0,
         Dims        => [others => 0],
         Total_Elems => 0,
         Datatype    =>
           (Class_Code => 16#FF#, Elem_Size => 1, Big_Endian => True),
         Data_Offset => 0,
         Data_Size   => 0,
         Is_Chunked  => False,
         Chunk_Btree => 0,
         Chunk_Dims  => [others => 0],
         Is_Filtered => False,
         Has_Shuffle => False,
         Has_Deflate => False,
         Chunk_Index => Index_None,
         Index_Addr  => 0,
         Index_Page_Bits => 0,
         Chunk_Count => 0,
         Chunk_Bytes => 0,
         Single_Stored => 0,
         Layout_Version => 0);
      Error := Unsupported;

      if D_BE then
         return;
      end if;
      if Rank not in 1 .. Max_Dims then
         return;
      end if;
      if Dim_Count /= Rank + 1 then
         return;
      end if;
      if D_Size not in 1 | 2 | 4 | 8 then
         return;
      end if;
      if C_Elem /= D_Size then
         return;
      end if;
      for D in 1 .. Max_Dims loop
         exit when D > Rank;
         if Dims (D) = 0
           or else C_Dims (D) = 0
           or else C_Dims (D) > Dims (D)
           or else Dims (D) mod C_Dims (D) /= 0
         then
            return;
         end if;
         declare
            G : constant Unsigned_64 := Dims (D) / C_Dims (D);
         begin
            if G = 0 or else G > Unsigned_64 (Max_Chunks) then
               return;
            end if;
            if Num_Chunks > Unsigned_64 (Max_Chunks) / G then
               return;
            end if;
            Num_Chunks := Num_Chunks * G;
            if Num_Chunks > Unsigned_64 (Max_Chunks) then
               return;
            end if;
         end;
         if Total > Unsigned_64'Last / Dims (D) then
            return;
         end if;
         Total := Total * Dims (D);
         if Chunk_Elems > Unsigned_64'Last / C_Dims (D) then
            return;
         end if;
         Chunk_Elems := Chunk_Elems * C_Dims (D);
      end loop;

      if Chunk_Elems = 0 or else Total mod Chunk_Elems /= 0 then
         return;
      end if;
      if Total / Chunk_Elems /= Num_Chunks then
         return;
      end if;
      if Total > Unsigned_64'Last / Unsigned_64 (D_Size) then
         return;
      end if;
      Data_Len := Total * Unsigned_64 (D_Size);
      if Chunk_Elems > Unsigned_64'Last / Unsigned_64 (D_Size) then
         return;
      end if;
      Chunk_Bytes := Chunk_Elems * Unsigned_64 (D_Size);
      if Chunk_Bytes = 0
        or else Chunk_Bytes > Unsigned_64 (Unsigned_32'Last)
        or else Data_Len /= Num_Chunks * Chunk_Bytes
      then
         return;
      end if;
      if F_Filtered then
         if not F_Shuffle and then not F_Deflate then
            return;
         end if;
         if Chunk_Bytes > Unsigned_64 (Max_Read_Chunk) then
            return;
         end if;
      else
         if F_Shuffle or else F_Deflate then
            return;
         end if;
      end if;

      --  Index-specific checks. A single-chunk index describes
      --  exactly one chunk; its filtered form carries the stored
      --  size, the unfiltered form uses the logical size.
      if Index not in Index_V1_Btree | Index_Single | Index_Fixed_Array
      then
         return;
      end if;
      if Num_Chunks > Unsigned_64 (Max_Chunks) then
         return;
      end if;
      if Index = Index_Single then
         if Num_Chunks /= 1 then
            return;
         end if;
         if F_Filtered then
            if Stored = 0
              or else Unsigned_64 (Stored)
                > Unsigned_64 (Max_Stored_Chunk)
            then
               return;
            end if;
         else
            Stored := Unsigned_32 (Chunk_Bytes);
         end if;
      end if;

      View :=
        (Rank        => Rank,
         Dims        => Dims,
         Total_Elems => Total,
         Datatype    =>
           (Class_Code => D_Class, Elem_Size => D_Size,
            Big_Endian => False),
         Data_Offset => 0,
         Data_Size   => Data_Len,
         Is_Chunked  => True,
         Chunk_Btree => (if Index = Index_V1_Btree then Index_Addr else 0),
         Chunk_Dims  => C_Dims,
         Is_Filtered => F_Filtered,
         Has_Shuffle => F_Shuffle,
         Has_Deflate => F_Deflate,
         Chunk_Index => Index,
         Index_Addr  => Index_Addr,
         Index_Page_Bits => Page_Bits,
         Chunk_Count => Natural (Num_Chunks),
         Chunk_Bytes => Chunk_Bytes,
         Single_Stored => Stored,
         Layout_Version => Layout_Ver);
      Error := None;
   end Finish_Chunked_Locate;

   procedure Parse_Single_Chunk_Node
     (Buf        : Byte_Buffer;
      Node_Pos   : Buffer_Index;
      S_Off      : Natural;
      Rank       : Natural;
      Total_Size : Unsigned_64;
      Data_Addr  : out File_Offset;
      Error      : out Error_Kind)
   is
      Used       : Unsigned_16;
      Key_Size   : Natural;
      P          : Buffer_Index;
      C_Size     : Unsigned_32;
      F_Mask     : Unsigned_32;
      Off        : Unsigned_64;
      Child      : Unsigned_64;
      Term_Size  : Unsigned_32;
      Undefined  : Unsigned_64;
   begin
      Data_Addr := 0;
      Error := Unsupported;

      if S_Off /= 2 and then S_Off /= 4 and then S_Off /= 8 then
         return;
      end if;
      if Rank not in 1 .. Max_Dims then
         return;
      end if;
      if Total_Size = 0 or else Total_Size > Unsigned_64 (Unsigned_32'Last) then
         return;
      end if;

      --  Header: TREE, type 1 (chunked), level 0, used 1.
      if Buf (Node_Pos) /= Character'Pos ('T')
        or else Buf (Node_Pos + 1) /= Character'Pos ('R')
        or else Buf (Node_Pos + 2) /= Character'Pos ('E')
        or else Buf (Node_Pos + 3) /= Character'Pos ('E')
      then
         return;
      end if;
      if Buf (Node_Pos + 4) /= 1 or else Buf (Node_Pos + 5) /= 0 then
         return;
      end if;
      Used := Get_U16_LE (Buf, Node_Pos + 6);
      if Used /= 1 then
         return;
      end if;

      --  Key0: size(4) mask(4) offsets((Rank+1)*8), then child(S_Off).
      Key_Size := 8 + (Rank + 1) * 8;
      P := Node_Pos + 24;
      C_Size := Get_U32_LE (Buf, P);
      if Unsigned_64 (C_Size) /= Total_Size then
         return;
      end if;
      F_Mask := Get_U32_LE (Buf, P + 4);
      if F_Mask /= 0 then
         return;
      end if;
      declare
         Q : Buffer_Index := P + 8;
      begin
         for I in 0 .. 8 loop
            exit when I > Rank;
            --  Node_Pos + 8_191 <= Buf'Last (Pre), so every key
            --  offset read stays inside the node buffer.
            pragma Loop_Invariant (Q = Node_Pos + 32 + 8 * I);
            Off := Get_U64_LE (Buf, Q);
            if Off /= 0 then
               return;
            end if;
            Q := Q + 8;
         end loop;
      end;
      Child := Get_Offset_LE (Buf, P + Buffer_Index (Key_Size), S_Off);
      if S_Off = 8 then
         Undefined := Unsigned_64'Last;
      elsif S_Off = 4 then
         Undefined := 16#FFFF_FFFF#;
      else
         Undefined := 16#FFFF#;
      end if;
      if Child = Undefined then
         return;
      end if;
      if Total_Size > Unsigned_64'Last - Child then
         Error := Bad_Offset;
         return;
      end if;
      --  Terminator Key1 must have size 0 (proves single entry).
      Term_Size :=
        Get_U32_LE (Buf, P + Buffer_Index (Key_Size + S_Off));
      if Term_Size /= 0 then
         return;
      end if;

      Data_Addr := Child;
      Error := None;
   end Parse_Single_Chunk_Node;

   procedure Parse_Chunk_Node
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      S_Off    : Natural;
      View     : Dataset_View;
      Plan     : out Chunk_Plan;
      Error    : out Error_Kind)
   is
      Used       : Unsigned_16;
      Key_Size   : Natural;
      Entry_Size : Natural;
      P          : Buffer_Index;
      C_Size     : Unsigned_32;
      F_Mask     : Unsigned_32;
      Child      : Unsigned_64;
      Undefined  : Unsigned_64;
      Elem_Size  : Natural;
      Chunk_E    : Unsigned_64 := 1;
      Expected   : Unsigned_64 := 1;
      C_Bytes    : Unsigned_64;
      Origin     : Dim_Array := [others => 0];
      Prev       : Dim_Array := [others => 0];
      Have_Prev  : Boolean := False;
   begin
      for I in Plan.Entries'Range loop
         Plan.Entries (I) :=
           (Origin => [others => 0], Addr => 0, Stored_Size => 0);
      end loop;
      Plan.Count := 0;
      Plan.Chunk_Bytes := 0;
      Error := Unsupported;

      if S_Off /= 2 and then S_Off /= 4 and then S_Off /= 8 then
         return;
      end if;
      if not View.Is_Chunked then
         return;
      end if;
      if View.Rank not in 1 .. Max_Dims then
         return;
      end if;
      Elem_Size := View.Datatype.Elem_Size;
      if Elem_Size not in 1 | 2 | 4 | 8 then
         return;
      end if;
      if View.Data_Size = 0 then
         return;
      end if;

      --  Exact-division grid (defense: Locate already checked).
      for D in 1 .. Max_Dims loop
         exit when D > View.Rank;
         if View.Chunk_Dims (D) = 0
           or else View.Dims (D) = 0
           or else View.Dims (D) mod View.Chunk_Dims (D) /= 0
         then
            return;
         end if;
         declare
            G : constant Unsigned_64 :=
              View.Dims (D) / View.Chunk_Dims (D);
         begin
            if G = 0 or else G > Unsigned_64 (Max_Chunks) then
               return;
            end if;
            if Expected > Unsigned_64 (Max_Chunks) / G then
               return;
            end if;
            Expected := Expected * G;
         end;
         if Chunk_E > Unsigned_64'Last / View.Chunk_Dims (D) then
            return;
         end if;
         Chunk_E := Chunk_E * View.Chunk_Dims (D);
      end loop;
      if Expected not in 1 .. Unsigned_64 (Max_Chunks) then
         return;
      end if;
      if Chunk_E = 0
        or else Chunk_E > Unsigned_64'Last / Unsigned_64 (Elem_Size)
      then
         return;
      end if;
      C_Bytes := Chunk_E * Unsigned_64 (Elem_Size);
      if C_Bytes = 0
        or else C_Bytes > Unsigned_64 (Unsigned_32'Last)
      then
         return;
      end if;
      if C_Bytes > Unsigned_64'Last / Expected then
         return;
      end if;
      if View.Data_Size /= Expected * C_Bytes then
         return;
      end if;
      if View.Is_Filtered then
         if not View.Has_Shuffle and then not View.Has_Deflate then
            return;
         end if;
         if C_Bytes = 0
           or else C_Bytes > Unsigned_64 (Max_Read_Chunk)
         then
            return;
         end if;
      else
         if View.Has_Shuffle or else View.Has_Deflate then
            return;
         end if;
      end if;

      --  Header: TREE, type 1 (chunked), level 0 (single leaf).
      if Buf (Node_Pos) /= Character'Pos ('T')
        or else Buf (Node_Pos + 1) /= Character'Pos ('R')
        or else Buf (Node_Pos + 2) /= Character'Pos ('E')
        or else Buf (Node_Pos + 3) /= Character'Pos ('E')
      then
         return;
      end if;
      if Buf (Node_Pos + 4) /= 1 or else Buf (Node_Pos + 5) /= 0 then
         return;
      end if;
      Used := Get_U16_LE (Buf, Node_Pos + 6);
      if Used not in 1 .. Unsigned_16 (Max_Chunks) then
         return;
      end if;
      if Unsigned_64 (Used) /= Expected then
         return;
      end if;

      Key_Size := 8 + (View.Rank + 1) * 8;
      Entry_Size := Key_Size + S_Off;
      P := Node_Pos + 24;

      for E in 1 .. Max_Chunks loop
         pragma Loop_Invariant (P >= Node_Pos);
         exit when E > Natural (Used);
         --  Entry must fit (8 KiB prefix covers the max; this
         --  check discharges every index below for the prover).
         if P + Buffer_Index (Entry_Size) + 3 > Buf'Last then
            Error := Truncated;
            return;
         end if;
         C_Size := Get_U32_LE (Buf, P);
         if View.Is_Filtered then
            --  Stored (post-filter) size may exceed the logical chunk
            --  when deflate expands incompressible data; libhdf5 keeps
            --  mask zero and records the larger size, so accept the
            --  compressBound headroom.
            if C_Size = 0
              or else Unsigned_64 (C_Size) > Unsigned_64 (Max_Stored_Chunk)
            then
               return;
            end if;
         else
            if Unsigned_64 (C_Size) /= C_Bytes then
               return;
            end if;
         end if;
         F_Mask := Get_U32_LE (Buf, P + 4);
         if F_Mask /= 0 then
            return;
         end if;
         for D in 0 .. 8 loop
            exit when D > View.Rank;
            declare
               Q   : constant Buffer_Index :=
                 P + Buffer_Index (8 + D * 8);
               Off : constant Unsigned_64 := Get_U64_LE (Buf, Q);
            begin
               if D < View.Rank then
                  if View.Chunk_Dims (D + 1) = 0 then
                     return;
                  end if;
                  if Off >= View.Dims (D + 1)
                    or else Off mod View.Chunk_Dims (D + 1) /= 0
                  then
                     return;
                  end if;
                  Origin (D + 1) := Off;
               else
                  if Off /= 0 then
                     return;
                  end if;
               end if;
            end;
         end loop;
         for D in View.Rank + 1 .. Max_Dims loop
            Origin (D) := 0;
         end loop;
         --  Sorted strictly increasing (B-tree order, no duplicates).
         if Have_Prev then
            declare
               Greater : Boolean := False;
               Less    : Boolean := False;
            begin
               for D in 1 .. Max_Dims loop
                  exit when D > View.Rank;
                  if Origin (D) > Prev (D) then
                     Greater := True;
                     exit;
                  elsif Origin (D) < Prev (D) then
                     Less := True;
                     exit;
                  end if;
               end loop;
               if Less or else not Greater then
                  return;
               end if;
            end;
         end if;
         Child := Get_Offset_LE (Buf, P + Buffer_Index (Key_Size), S_Off);
         if S_Off = 8 then
            Undefined := Unsigned_64'Last;
         elsif S_Off = 4 then
            Undefined := 16#FFFF_FFFF#;
         else
            Undefined := 16#FFFF#;
         end if;
         if Child = Undefined then
            return;
         end if;
         declare
            Stored : constant Unsigned_64 := Unsigned_64 (C_Size);
         begin
            if Stored = 0 or else Stored > Unsigned_64'Last - Child then
               Error := Bad_Offset;
               return;
            end if;
            --  No overlapping chunk storage (corrupt maps refuse).
            --  Stored regions must not overlap (filtered sizes vary).
            for J in 1 .. Max_Chunks loop
               exit when J >= E;
               declare
                  A : constant Unsigned_64 := Plan.Entries (J).Addr;
                  B : constant Unsigned_64 :=
                    Unsigned_64 (Plan.Entries (J).Stored_Size);
               begin
                  if B = 0 then
                     return;
                  end if;
                  if not (Child + Stored <= A or else A + B <= Child)
                  then
                     return;
                  end if;
               end;
            end loop;
         end;
         Plan.Entries (E) :=
           (Origin => Origin, Addr => Child,
            Stored_Size => C_Size);
         Prev := Origin;
         Have_Prev := True;
         P := P + Buffer_Index (Entry_Size);
      end loop;

      --  Terminator key must have size 0 (proves single node).
      if P + 3 > Buf'Last then
         Error := Truncated;
         return;
      end if;
      if Get_U32_LE (Buf, P) /= 0 then
         return;
      end if;

      Plan.Count := Natural (Used);
      Plan.Chunk_Bytes := C_Bytes;
      Error := None;
   end Parse_Chunk_Node;

   procedure Next_Segment
     (Cur     : in out Read_Cursor;
      Want    : Natural;
      Seg_Offset : out File_Offset;
      Len     : out Natural;
      Error   : out Error_Kind)
   is
      Take : Unsigned_64;
   begin
      Seg_Offset := 0;
      Len := 0;
      Error := Truncated;

      if Cur.Remaining = 0 then
         return;
      end if;

      --  Take = min (Remaining, Want); both sides fit in Natural here:
      --  Remaining can exceed Natural'Last only when the caller queued
      --  a multi-gibibyte range, so clamp through Unsigned_64 first.
      if Cur.Remaining <= Unsigned_64 (Want) then
         Take := Cur.Remaining;
      else
         Take := Unsigned_64 (Want);
      end if;

      --  Guard the offset advance against 64-bit wrap.
      if Take > Unsigned_64'Last - Cur.Next_At then
         Error := Bad_Offset;
         return;
      end if;

      Seg_Offset := Cur.Next_At;
      Len := Natural (Take);
      Cur.Next_At := Cur.Next_At + Take;
      Cur.Remaining := Cur.Remaining - Take;
      Error := None;
   end Next_Segment;

   procedure Locate
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      View    : out Dataset_View;
      Error   : out Error_Kind)
   is
      Msg_Count : Unsigned_16;
      Hdr_Size  : Unsigned_32;
      P         : Buffer_Index;
      M_Type    : Unsigned_16;
      M_Size    : Unsigned_16;
      Rank      : Natural := 0;
      Dims      : Dim_Array := [others => 0];
      Slots     : Natural;
      Need      : Natural;
      D_Class   : Unsigned_8 := 16#FF#;
      D_Size    : Natural := 0;
      D_BE      : Boolean := False;
      Have_Space : Boolean := False;
      Have_Type  : Boolean := False;
      Have_Data  : Boolean := False;
      Data_Addr : Unsigned_64 := 0;
      Have_Chunked : Boolean := False;
      Has_Filter_Raw : Boolean := False;
      Filter_Pos   : Buffer_Index := Buffer_Index'First;
      Filter_Size  : Natural := 0;
      F_Filtered : Boolean := False;
      F_Shuffle  : Boolean := False;
      F_Deflate  : Boolean := False;
      Chunk_Btree  : Unsigned_64 := 0;
      Dim_Count    : Natural := 0;
      C_Dims       : Dim_Array := [others => 0];
      C_Elem       : Natural := 0;
      Idx_Kind     : Chunk_Index_Kind := Index_None;
      Idx_Addr     : Unsigned_64 := 0;
      Idx_Page_Bits : Natural := 0;
      Single_Stored : Unsigned_32 := 0;
      Layout_Ver   : Natural := 0;
   begin
      View :=
        (Rank        => 0,
         Dims        => [others => 0],
         Total_Elems => 0,
         Datatype    =>
           (Class_Code => 16#FF#, Elem_Size => 1, Big_Endian => True),
         Data_Offset => 0,
         Data_Size   => 0,
         Is_Chunked  => False,
         Chunk_Btree => 0,
         Chunk_Dims  => [others => 0],
         Is_Filtered => False,
         Has_Shuffle => False,
         Has_Deflate => False,
         Chunk_Index => Index_None,
         Index_Addr  => 0,
         Index_Page_Bits => 0,
         Chunk_Count => 0,
         Chunk_Bytes => 0,
         Single_Stored => 0,
         Layout_Version => 0);
      Error := Bad_Version;

      --  Object header v1 prefix is 16 bytes: version(1)
      --  reserved(1) msg_count(2) refcount(4) header_size(4)
      --  reserved(4). Messages are 8-byte aligned; the stored size
      --  already includes body padding to a multiple of eight.
      if Buf (Hdr_Pos) /= 1 then
         return;
      end if;
      Msg_Count := Get_U16_LE (Buf, Hdr_Pos + 2);
      Hdr_Size := Get_U32_LE (Buf, Hdr_Pos + 8);
      pragma Unreferenced (Hdr_Size);

      Error := Unsupported;
      if Msg_Count = 0 or else Msg_Count > 64 then
         return;
      end if;

      P := Hdr_Pos + 16;
      for M in 1 .. 64 loop
         pragma Loop_Invariant (P >= Hdr_Pos + 16);
         pragma Loop_Invariant (P <= Hdr_Pos + 16 + 1_032 * (M - 1));
         exit when M > Natural (Msg_Count);
         --  Message header: type(2) size(2) flags(1) reserved(3).
         --  Two-stage bound: 8 bytes for the header, then the whole
         --  body must fit the chunk we were given. Every body read
         --  below stays inside P + 8 .. P + 8 + M_Size - 1.
         --  Written addition-first: no step can overflow because
         --  Buffer_Index leaves Max_Chunk_Size headroom.
         if P + 7 > Buf'Last then
            Error := Truncated;
            return;
         end if;
         M_Type := Get_U16_LE (Buf, P);
         M_Size := Get_U16_LE (Buf, P + 2);

         if M_Size > 1_024 then
            --  Out-of-scope message (the supported attribute subset
            --  is far below 1 KiB); refuse rather than skip.
            Error := Unsupported;
            return;
         end if;
         if P + 8 + Natural (M_Size) > Buf'Last + 1 then
            Error := Truncated;
            return;
         end if;

         if M_Type = Msg_Dataspace then
            --  v1: ver(1) ndims(1) flags(1) res(5) then S_Len-sized
            --  dims (all current, then all maxima); permutation
            --  indices change element order and stay Unsupported.
            --  v2 drops the permutation index and adds a type byte:
            --  ver(1) ndims(1) flags(1) type(1), only simple (1).
            if Natural (M_Size) >= 4 then
               declare
                  Ver    : constant Unsigned_8 := Buf (P + 8);
                  D_Num  : constant Natural := Natural (Buf (P + 9));
                  Sp_Flg : constant Unsigned_8 := Buf (P + 10);
                  Sp_Type : constant Unsigned_8 := Buf (P + 11);
                  Body_Hdr : Natural := 0;
                  Valid  : Boolean := False;
               begin
                  if Ver = 1 and then Natural (M_Size) >= 8 then
                     Body_Hdr := 8;
                     Valid := D_Num in 1 .. Max_Dims
                       and then (Sp_Flg and 16#02#) = 0;
                  elsif Ver = 2 then
                     Body_Hdr := 4;
                     Valid := Sp_Type = 1
                       and then D_Num in 1 .. Max_Dims;
                  end if;
                  if Valid then
                     Slots :=
                       D_Num * (if (Sp_Flg and 16#01#) /= 0 then 2
                                else 1);
                     Need := Body_Hdr + Slots * S_Len;
                     if Natural (M_Size) >= Need then
                        Rank := D_Num;
                        for D in 1 .. Max_Dims loop
                           exit when D > D_Num;
                           declare
                              Off : constant Natural :=
                                8 + Body_Hdr + (D - 1) * S_Len;
                              Q   : constant Buffer_Index :=
                                P + Buffer_Index (Off);
                           begin
                              Dims (D) :=
                                Get_Offset_LE (Buf, Q, S_Len);
                           end;
                        end loop;
                        Have_Space := True;
                     end if;
                  end if;
               end;
            end if;
         elsif M_Type = Msg_Datatype then
            --  class+ver(1) bits(3) size(4): fixed(0)/float(1) only.
            --  Raw is range-checked before converting to Natural:
            --  a raw dimension size above Natural'Last must not raise.
            if M_Size >= 8 then
               D_Class := Buf (P + 8) and 16#0F#;
               declare
                  Raw : constant Unsigned_32 := Get_U32_LE (Buf, P + 12);
               begin
                  D_Size := (if Raw in 1 | 2 | 4 | 8 then Natural (Raw)
                             else 0);
               end;
               D_BE := (Buf (P + 9) and 16#01#) /= 0;
               if (D_Class = Class_Fixed_Point
                   or else D_Class = Class_Floating)
                 and then D_Size /= 0
               then
                  Have_Type := True;
               end if;
            end if;
         elsif M_Type = Msg_Data_Layout then
            if M_Size < 2 or else P + 9 > Buf'Last then
               Error := Truncated;
               return;
            end if;
            --  Contiguous: versions 3/4/5 share the same body (class
            --  byte, then address and length).
            if Natural (M_Size) >= 2 + S_Off
              and then Buf (P + 8) in 3 .. 5
              and then Buf (P + 9) = Layout_Contiguous
            then
               Data_Addr := Get_Offset_LE (Buf, P + 10, S_Off);
               Have_Data := True;
            elsif M_Size >= 3
              and then Buf (P + 8) = 3
              and then Buf (P + 9) = Layout_Chunked
            then
               --  v3 chunked: ver(1) class(1) dim(1) btree(S_Off)
               --  then dim*U32 dims (chunk dims, last is elem size).
               declare
                  DC : constant Natural := Natural (Buf (P + 10));
               begin
                  if DC in 2 .. 9
                    and then Natural (M_Size) >= 3 + S_Off + DC * 4
                  then
                     Chunk_Btree := Get_Offset_LE (Buf, P + 11, S_Off);
                     Dim_Count := DC;
                     C_Elem := 0;
                     for I in 1 .. 8 loop
                        exit when I > DC;
                        declare
                           Off : constant Natural :=
                             11 + S_Off + (I - 1) * 4;
                           Raw : constant Unsigned_32 :=
                             Get_U32_LE (Buf, P + Buffer_Index (Off));
                        begin
                           if Raw > Unsigned_32 (Natural'Last) then
                              Dim_Count := 0;
                              exit;
                           end if;
                           if I < DC then
                              C_Dims (I) := Unsigned_64 (Raw);
                           else
                              C_Elem := Natural (Raw);
                           end if;
                        end;
                     end loop;
                     --  Rank 8 needs the 9th dim (elem size) separately.
                     if DC = 9 and then Dim_Count = 9 then
                        declare
                           Raw9 : constant Unsigned_32 :=
                             Get_U32_LE
                               (Buf,
                                P + Buffer_Index (11 + S_Off + 8 * 4));
                        begin
                           if Raw9 > Unsigned_32 (Natural'Last) then
                              Dim_Count := 0;
                           else
                              C_Elem := Natural (Raw9);
                           end if;
                        end;
                     end if;
                     if Dim_Count in 2 .. 9 then
                        Layout_Ver := 3;
                        Idx_Kind := Index_V1_Btree;
                        Idx_Addr := Chunk_Btree;
                        Have_Chunked := True;
                     end if;
                  end if;
               end;
            elsif Buf (P + 8) in 4 | 5
              and then Buf (P + 9) = Layout_Chunked
              and then Natural (M_Size) >= 6
            then
               --  v4/v5 chunked: ver(1) class(1) flags(1) dims(1)
               --  enc_len(1) then dims, index type, index info and
               --  the index address. Body offsets below are relative
               --  to the body (P + 8).
               declare
                  Flags : constant Unsigned_8 := Buf (P + 10);
                  DC    : constant Natural := Natural (Buf (P + 11));
                  Enc   : constant Natural := Natural (Buf (P + 12));
                  Type_Off : Natural;
               begin
                  if DC in 2 .. 9
                    and then Enc in 1 .. 8
                    and then (Flags and 16#FC#) = 0
                    and then Natural (M_Size) >= 5 + DC * Enc + 1
                  then
                     Dim_Count := DC;
                     C_Elem := 0;
                     for I in 1 .. 8 loop
                        exit when I > DC;
                        declare
                           Off : constant Natural :=
                             13 + (I - 1) * Enc;
                           Raw : constant Unsigned_64 :=
                             Get_LE_Var
                               (Buf, P + Buffer_Index (Off), Enc);
                        begin
                           if I < DC then
                              C_Dims (I) := Raw;
                           elsif Raw > Unsigned_64 (Natural'Last) then
                              Dim_Count := 0;
                              exit;
                           else
                              C_Elem := Natural (Raw);
                           end if;
                        end;
                     end loop;
                     Type_Off := 5 + DC * Enc;
                     if Dim_Count = DC then
                        declare
                           IT : constant Unsigned_8 :=
                             Buf (P + Buffer_Index (8 + Type_Off));
                        begin
                           if IT = 1 then
                              --  Single Chunk; filtered form carries
                              --  a stored size and filter mask.
                              declare
                                 Pos : Natural := Type_Off + 1;
                                 Stored : Unsigned_64 := 0;
                                 Mask   : Unsigned_32 := 0;
                              begin
                                 if (Flags and 16#02#) /= 0 then
                                    if Natural (M_Size)
                                      < Pos + S_Len + 4
                                    then
                                       Dim_Count := 0;
                                    else
                                       Stored := Get_Offset_LE
                                         (Buf,
                                          P + Buffer_Index (8 + Pos),
                                          S_Len);
                                       Mask := Get_U32_LE
                                         (Buf,
                                          P + Buffer_Index
                                            (8 + Pos + S_Len));
                                       Pos := Pos + S_Len + 4;
                                    end if;
                                 end if;
                                 if Dim_Count = DC
                                   and then Mask = 0
                                   and then Natural (M_Size)
                                     >= Pos + S_Off
                                 then
                                    if Stored
                                      > Unsigned_64 (Unsigned_32'Last)
                                    then
                                       Dim_Count := 0;
                                    else
                                       Idx_Addr := Get_Offset_LE
                                         (Buf,
                                          P + Buffer_Index (8 + Pos),
                                          S_Off);
                                       Single_Stored :=
                                         Unsigned_32 (Stored);
                                       Layout_Ver :=
                                         Natural (Buf (P + 8));
                                       Idx_Kind := Index_Single;
                                       Have_Chunked := True;
                                    end if;
                                 end if;
                              end;
                           elsif IT = 3 then
                              --  Fixed Array: page bits then address.
                              if Natural (M_Size)
                                >= Type_Off + 2 + S_Off
                              then
                                 Idx_Page_Bits :=
                                   Natural
                                     (Buf (P + Buffer_Index
                                             (8 + Type_Off + 1)));
                                 Idx_Addr := Get_Offset_LE
                                   (Buf,
                                    P + Buffer_Index
                                      (8 + Type_Off + 2),
                                    S_Off);
                                 Layout_Ver :=
                                   Natural (Buf (P + 8));
                                 Idx_Kind := Index_Fixed_Array;
                                 Have_Chunked := True;
                              else
                                 Dim_Count := 0;
                              end if;
                           end if;
                        end;
                     end if;
                  end if;
               end;
            end if;
         elsif M_Type = Msg_Filter_Pipeline then
            if Has_Filter_Raw then
               Error := Unsupported;
               return;
            end if;
            if M_Size not in 8 .. 120 then
               Error := Unsupported;
               return;
            end if;
            Has_Filter_Raw := True;
            Filter_Pos := P + 8;
            Filter_Size := Natural (M_Size);
         elsif M_Type = Msg_Continuation then
            --  Phase 1 stores the whole header in one chunk.
            Error := Unsupported;
            return;
         end if;

         --  Advance past header(8) + body, 8-byte aligned.
         --  Adv in 8 .. 1039; the Loop_Invariant above plus the
         --  Buf'Last bound keep P inside Buffer_Index.
         declare
            Adv : constant Integer :=
              8 + Integer (M_Size) + ((-(Integer (M_Size))) mod 8);
         begin
            P := P + Buffer_Index (Adv);
         end;
      end loop;

      if Has_Filter_Raw then
         if not Have_Type or else D_Size not in 1 | 2 | 4 | 8 then
            Error := Unsupported;
            return;
         end if;
         if Have_Data or else not Have_Chunked then
            Error := Unsupported;
            return;
         end if;
         if Filter_Pos < Buf'First then
            Error := Unsupported;
            return;
         end if;
         if Filter_Size not in 8 .. 120 then
            Error := Unsupported;
            return;
         end if;
         if Filter_Pos + Buffer_Index (Filter_Size) > Buf'Last + 1 then
            Error := Truncated;
            return;
         end if;
         declare
            FS : Boolean := False;
            FD : Boolean := False;
            FE : Error_Kind;
         begin
            Parse_Filter_Pipeline
              (Buf, Filter_Pos, Filter_Size, D_Size, FS, FD, FE);
            if FE /= None then
               Error := FE;
               return;
            end if;
            F_Shuffle := FS;
            F_Deflate := FD;
            F_Filtered := True;
         end;
      end if;

      if not (Have_Space and then Have_Type
              and then (Have_Data xor Have_Chunked))
      then
         Error := Unsupported;
         return;
      end if;

      --  Runtime re-validation: the walk above sets these only on
      --  matching messages, but the facts are loop-carried and the
      --  prover cannot follow them cheaply. Re-checking here is both
      --  honest defense and the discharge for every check below
      --  (divide-by-zero, conversions, view bounds).
      if Rank not in 1 .. Max_Dims
        or else D_Size = 0
        or else (D_Class /= Class_Fixed_Point
                 and then D_Class /= Class_Floating)
      then
         Error := Unsupported;
         return;
      end if;

      if Have_Chunked then
         Finish_Chunked_Locate
           (Rank, Dims, D_Class, D_Size, D_BE,
            Idx_Kind, Idx_Addr, Idx_Page_Bits, Single_Stored,
            Layout_Ver, Dim_Count, C_Dims, C_Elem,
            F_Filtered, F_Shuffle, F_Deflate, View, Error);
      else
         Finish_Locate
           (Rank, Dims, D_Class, D_Size, D_BE, Data_Addr, View, Error);
      end if;
   end Locate;

end Hd5_Spot.Dataset;
