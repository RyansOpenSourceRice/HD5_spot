--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (On);

package body Hdf5_Spot.Symbol is

   procedure Parse_Header
     (Buf     : Byte_Buffer;
      Hdr_Pos : Buffer_Index;
      S_Off   : Natural;
      Table   : out Symbol_Table;
      Error   : out Error_Kind)
   is
      Msg_Count : Unsigned_16;
      P         : Buffer_Index;
      M_Type    : Unsigned_16;
      M_Size    : Unsigned_16;
      B_Addr    : Unsigned_64;
      H_Addr    : Unsigned_64;
   begin
      Table := (Btree_Addr => 0, Heap_Addr => 0);
      Error := Bad_Version;

      if Buf (Hdr_Pos) /= 1 then
         return;
      end if;
      Msg_Count := Get_U16_LE (Buf, Hdr_Pos + 2);

      Error := Unsupported;
      if Msg_Count = 0 or else Msg_Count > 64 then
         return;
      end if;

      P := Hdr_Pos + 16;
      for M in 1 .. 64 loop
         pragma Loop_Invariant (P >= Hdr_Pos + 16);
         pragma Loop_Invariant (P <= Hdr_Pos + 16 + 1_032 * (M - 1));
         exit when M > Natural (Msg_Count);
         --  Same two-stage bound as Dataset.Locate. Messages above
         --  1 KiB are out of scope (Unsupported), which keeps every
         --  cursor step provably in range.
         if P + 7 > Buf'Last then
            Error := Truncated;
            return;
         end if;
         M_Type := Get_U16_LE (Buf, P);
         M_Size := Get_U16_LE (Buf, P + 2);

         if M_Size > 1_024 then
            Error := Unsupported;
            return;
         end if;
         if P + 8 + Natural (M_Size) > Buf'Last + 1 then
            Error := Truncated;
            return;
         end if;

         if M_Type = Msg_Symbol_Table then
            if M_Size >= 2 * Unsigned_16 (S_Off) then
               B_Addr := Get_Offset_LE (Buf, P + 8, S_Off);
               H_Addr :=
                 Get_Offset_LE (Buf, P + 8 + Buffer_Index (S_Off), S_Off);
               if B_Addr = Unsigned_64'Last
                 or else H_Addr = Unsigned_64'Last
               then
                  Error := Unsupported;
                  return;
               end if;
               Table := (Btree_Addr => B_Addr, Heap_Addr => H_Addr);
               Error := None;
               return;
            end if;
            Error := Unsupported;
            return;
         end if;

         declare
            Adv : constant Integer :=
              8 + Integer (M_Size) + ((-(Integer (M_Size))) mod 8);
         begin
            P := P + Buffer_Index (Adv);
         end;
      end loop;
   end Parse_Header;

   procedure Parse_Btree_Head
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      S_Off    : Natural;
      S_Len    : Natural;
      Head     : out Btree_Head;
      Error    : out Error_Kind)
   is
      Used : Unsigned_16;
   begin
      Head := (Node_Type => 16#FF#, Level => 0, Entries_Used => 0);
      Error := Bad_Signature;

      if Buf (Node_Pos .. Node_Pos + 3) /= Btree_Signature then
         return;
      end if;
      if Buf (Node_Pos + 4) /= Group_Btree_Type then
         Error := Unsupported;
         return;
      end if;
      Used := Get_U16_LE (Buf, Node_Pos + 6);
      if Natural (Used) > Max_Btree_Entries (S_Off, S_Len) then
         Error := Unsupported;
         return;
      end if;
      Head :=
        (Node_Type    => Group_Btree_Type,
         Level        => Buf (Node_Pos + 5),
         Entries_Used => Natural (Used));
      Error := None;
   end Parse_Btree_Head;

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
   is
      Stride : constant Natural := S_Len + S_Off;
      Off    : constant Natural := I * Stride;
      Base   : constant Buffer_Index :=
        Node_Pos + Buffer_Index (8 + 2 * S_Off + Off);
      Key_At   : constant Buffer_Index := Base;
      Child_At : constant Buffer_Index := Base + Buffer_Index (S_Len);
   begin
      Error := None;
      Key_Off := Get_Offset_LE (Buf, Key_At, S_Len);
      Child_Addr := Get_Offset_LE (Buf, Child_At, S_Off);
   end Btree_Entry;

   procedure Parse_Snod_Head
     (Buf      : Byte_Buffer;
      Node_Pos : Buffer_Index;
      S_Off    : Natural;
      Count    : out Natural;
      Error    : out Error_Kind)
   is
      N : Unsigned_16;
   begin
      Count := 0;
      Error := Bad_Signature;

      if Buf (Node_Pos .. Node_Pos + 3) /= Snod_Signature then
         return;
      end if;
      if Buf (Node_Pos + 4) /= Snod_Version then
         Error := Bad_Version;
         return;
      end if;
      N := Get_U16_LE (Buf, Node_Pos + 6);
      if Natural (N) > Max_Snod_Entries (S_Off) then
         Error := Unsupported;
         return;
      end if;
      Count := Natural (N);
      Error := None;
   end Parse_Snod_Head;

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
   is
      Stride  : constant Natural := Snod_Entry_Bytes (S_Off);
      Off     : constant Natural := I * Stride;
      Base    : constant Buffer_Index :=
        Node_Pos + Buffer_Index (8 + Off);
      Hdr_At  : constant Buffer_Index := Base + Buffer_Index (S_Off);
      Cache_At : constant Buffer_Index :=
        Base + Buffer_Index (2 * S_Off);
   begin
      Error := None;
      Name_Off := Get_Offset_LE (Buf, Base, S_Off);
      Hdr_Addr := Get_Offset_LE (Buf, Hdr_At, S_Off);
      Cache := Buf (Cache_At);
      if Cache > 2 then
         Error := Bad_Layout;
      end if;
   end Snod_Entry;

   procedure Parse_Heap_Head
     (Buf     : Byte_Buffer;
      Pos     : Buffer_Index;
      S_Off   : Natural;
      S_Len   : Natural;
      Head    : out Heap_Head;
      Error   : out Error_Kind)
   is
      P    : Buffer_Index;
      Size : Unsigned_64;
   begin
      Head := (Data_Addr => 0, Data_Size => 0);
      Error := Bad_Signature;

      if Buf (Pos .. Pos + 3) /= Heap_Signature then
         return;
      end if;
      if Buf (Pos + 4) /= Heap_Version then
         Error := Bad_Version;
         return;
      end if;
      --  Cursor reads, as in Superblock.Parse: each step is small,
      --  so every bound check stays a one-line linear fact.
      P := Pos + 8;
      Size := Get_Offset_LE (Buf, P, S_Len);
      P := P + Buffer_Index (S_Len);
      --  Free-list head (S_Len bytes) is skipped.
      P := P + Buffer_Index (S_Len);
      Head :=
        (Data_Addr => Get_Offset_LE (Buf, P, S_Off),
         Data_Size => Size);
      Error := None;
   end Parse_Heap_Head;

   procedure Heap_Name
     (Seg   : Byte_Buffer;
      Name  : out Byte_Buffer;
      Len   : out Natural;
      Error : out Error_Kind)
   is
      Q : Buffer_Index := Seg'First;
      N : Buffer_Index := Name'First;
   begin
      --  Fully defined on every path: callers may read Name (1 .. Len)
      --  only, but Silver requires the whole out buffer initialized.
      Name := [others => 0];
      Len := 0;
      Error := Truncated;
      for I in 1 .. Name'Length loop
         pragma Loop_Invariant (Q >= Seg'First);
         pragma Loop_Invariant (Q <= Seg'Last + 1);
         pragma Loop_Invariant (N >= Name'First);
         pragma Loop_Invariant (N <= Name'Last);
         exit when Q > Seg'Last;
         if Seg (Q) = 0 then
            Len := I - 1;
            Error := None;
            return;
         end if;
         Name (N) := Seg (Q);
         Len := I;
         exit when N = Name'Last;
         Q := Q + 1;
         N := N + 1;
      end loop;
   end Heap_Name;

end Hdf5_Spot.Symbol;
