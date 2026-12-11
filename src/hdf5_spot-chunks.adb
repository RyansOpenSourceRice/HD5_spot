--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Hdf5_Spot.Object_Header;
with Hdf5_Spot.V1_Chunk_Tree;

package body Hdf5_Spot.Chunks is

   use Hdf5_Spot.Stream_File;

   subtype Dim_Array is Dataset.Dim_Array;
   subtype Chunk_Entry is Dataset.Chunk_Entry;
   subtype Chunk_Raw is Dataset.Chunk_Raw;

   use type Dataset.Dim_Array;

   function Total (Cur : Cursor) return Unsigned_64 is
     (Cur.Total);

   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
        when 2 => 16#FFFF#,
        when 4 => 16#FFFF_FFFF#,
        when others => Unsigned_64'Last)
   with Inline;

   function Index_To_Origin
     (View : Dataset.Dataset_View; Index : Unsigned_64) return Dim_Array
   is
      Idx : Unsigned_64 := Index;
      O   : Dim_Array := [others => 0];
   begin
      for K in 1 .. Dataset.Max_Dims loop
         exit when K > View.Rank;
         declare
            D : constant Natural := View.Rank + 1 - K;
            CD : constant Unsigned_64 := View.Chunk_Dims (D);
            DM : constant Unsigned_64 := View.Dims (D);
         begin
            if CD = 0 or else DM = 0 then
               return [others => 0];
            end if;
            declare
               G : constant Unsigned_64 := (DM - 1) / CD + 1;
            begin
               O (D) := (Idx mod G) * CD;
               Idx := Idx / G;
            end;
         end;
      end loop;
      return O;
   end Index_To_Origin;

   function Less_Or_Equal
     (A, B : Dim_Array; Rank : Natural) return Boolean
   is
   begin
      for D in 1 .. Dataset.Max_Dims loop
         exit when D > Rank;
         if A (D) < B (D) then
            return True;
         elsif A (D) > B (D) then
            return False;
         end if;
      end loop;
      return True;
   end Less_Or_Equal;

   function Less_Than (A, B : Dim_Array; Rank : Natural) return Boolean is
     (Less_Or_Equal (A, B, Rank)
      and then (for some D in 1 .. Rank => A (D) < B (D)));

   procedure Make_Entry
     (C     : Cursor;
      Index : Unsigned_64;
      Raw   : Chunk_Raw;
      Ent : out Chunk_Entry;
      Error : out Error_Kind)
   is
      O : constant Dim_Array := Index_To_Origin (C.View, Index);
      L : constant Unsigned_64 :=
        Dataset.Chunk_Logical_Bytes (C.View, O);
      S : Unsigned_64 := Raw.Stored_Size;
   begin
      Ent := (Origin => O, Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      Error := Bad_Layout;
      if L = 0 then
         return;
      end if;
      if not Raw.Defined then
         Ent.Logical_Bytes := L;
         Error := None;
         return;
      end if;
      if Raw.Addr = 0 then
         return;
      end if;
      if C.View.Is_Filtered then
         if S = 0 or else S > Unsigned_64 (Max_Stored_Chunk)
           or else Raw.Filter_Mask /= 0
         then
            return;
         end if;
      else
         if Raw.Filter_Mask /= 0 then
            return;
         end if;
         if S /= 0 and then S /= C.View.Chunk_Bytes then
            return;
         end if;
         S := C.View.Chunk_Bytes;
      end if;
      Ent := (Origin => O, Logical_Bytes => L, Addr => Raw.Addr,
                Stored_Size => S, Filter_Mask => 0, Defined => True);
      Error := None;
   end Make_Entry;

   --  ------------------------------------------------------------------
   --  v1 B-tree
   --  ------------------------------------------------------------------

   procedure V1_Load
     (C     : in out Cursor;
      Addr  : File_Offset;
      Hdr   : out V1_Chunk_Tree.Header;
      Error : out Error_Kind)
   is
      E     : Error_Kind;
      Bytes : Natural;
   begin
      Hdr := (Level => 0, Used => 0, Left => 0, Right => 0);
      Error := Bad_Layout;
      if Addr = 0 then
         return;
      end if;
      Read_At (C.H, Addr, C.Node (1 .. 24), E);
      if E /= None then
         Error := E;
         return;
      end if;
      V1_Chunk_Tree.Parse_Header (C.Node, 1, C.S_Off, Hdr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Hdr.Used > Max_Node_Bytes then
         Error := Unsupported;
         return;
      end if;
      Bytes := V1_Chunk_Tree.Node_Bytes (C.View.Rank, C.S_Off, Hdr.Used);
      if Bytes < 24 or else Bytes > Max_Node_Bytes then
         Error := Unsupported;
         return;
      end if;
      Read_At (C.H, Addr, C.Node (1 .. Buffer_Index (Bytes)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      V1_Chunk_Tree.Parse_Header (C.Node, 1, C.S_Off, Hdr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.V1_Node_Addr := Addr;
      C.V1_Node_Valid := True;
      Error := None;
   end V1_Load;

   procedure Open_V1 (C : in out Cursor; Error : out Error_Kind) is
      Hdr : V1_Chunk_Tree.Header;
      E   : Error_Kind;
   begin
      Error := Unsupported;
      if C.View.Index_Addr = Undefined_Offset (C.S_Off) then
         return;
      end if;
      V1_Load (C, C.View.Index_Addr, Hdr, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.V1_Top := 1;
      C.V1_Stack (1) :=
        (Addr => C.View.Index_Addr, Level => Hdr.Level,
         NRec => Hdr.Used, Pos => 0, Child_Done => False);
      Error := None;
   end Open_V1;

   procedure Next_V1
     (C     : in out Cursor;
      Index : out Unsigned_64;
      Ent : out Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind)
   is
      F     : Frame;
      Hdr   : V1_Chunk_Tree.Header;
      Raw   : Chunk_Raw;
      O     : Dim_Array;
      Last  : Unsigned_64;
      E     : Error_Kind;
      Lin   : Unsigned_64;
   begin
      Done := False;
      Error := None;
      Index := 0;
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      loop
         if C.V1_Top = 0 then
            Done := True;
            return;
         end if;
         F := C.V1_Stack (C.V1_Top);
         if F.Level = 0 then
            if F.Pos < F.NRec then
               V1_Load (C, F.Addr, Hdr, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               V1_Chunk_Tree.Decode_Entry
                 (C.Node, 1, C.S_Off, C.View.Rank, F.Pos, Hdr,
                  Raw, O, Last, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               C.V1_Stack (C.V1_Top).Pos := F.Pos + 1;
               if Raw.Defined then
                  Lin := Dataset.Linear_Index (C.View, O);
                  if Lin >= C.Total then
                     Error := Bad_Layout;
                     return;
                  end if;
                  Make_Entry (C, Lin, Raw, Ent, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  if Ent.Defined then
                     Index := Lin;
                     return;
                  end if;
               end if;
            else
               C.V1_Top := C.V1_Top - 1;
            end if;
         else
            if F.Pos < F.NRec then
               V1_Load (C, F.Addr, Hdr, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               V1_Chunk_Tree.Decode_Entry
                 (C.Node, 1, C.S_Off, C.View.Rank, F.Pos, Hdr,
                  Raw, O, Last, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               C.V1_Stack (C.V1_Top).Pos := F.Pos + 1;
               if Raw.Defined then
                  declare
                     Child_Hdr : V1_Chunk_Tree.Header;
                  begin
                     V1_Load (C, Raw.Addr, Child_Hdr, E);
                     if E /= None then
                        Error := E;
                        return;
                     end if;
                     if Child_Hdr.Level + 1 /= F.Level then
                        Error := Bad_Layout;
                        return;
                     end if;
                     if C.V1_Top = Max_Depth + 2 then
                        Error := Unsupported;
                        return;
                     end if;
                     C.V1_Top := C.V1_Top + 1;
                     C.V1_Stack (C.V1_Top) :=
                       (Addr => Raw.Addr, Level => Child_Hdr.Level,
                        NRec => Child_Hdr.Used, Pos => 0,
                        Child_Done => False);
                  end;
               end if;
            else
               C.V1_Top := C.V1_Top - 1;
            end if;
         end if;
      end loop;
   end Next_V1;

   procedure Find_V1
     (C     : in out Cursor;
      Index : Unsigned_64;
      Ent : out Chunk_Entry;
      Defined : out Boolean;
      Error : out Error_Kind)
   is
      Target : constant Dim_Array := Index_To_Origin (C.View, Index);
      Addr   : File_Offset := C.View.Index_Addr;
      Level  : Natural := 0;
      Hdr    : V1_Chunk_Tree.Header;
      Raw    : Chunk_Raw;
      O      : Dim_Array;
      Last   : Unsigned_64;
      E      : Error_Kind;
      Idx    : Natural;
      Found  : Boolean;
   begin
      Ent := (Origin => Target, Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      Defined := False;
      Error := None;
      declare
         First : Boolean := True;
      begin
      loop
         V1_Load (C, Addr, Hdr, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if First then
            Level := Hdr.Level;
            First := False;
         elsif Hdr.Level /= Level then
            Error := Bad_Layout;
            return;
         end if;
         if Hdr.Level = 0 then
            for I in 0 .. Hdr.Used - 1 loop
               V1_Chunk_Tree.Decode_Entry
                 (C.Node, 1, C.S_Off, C.View.Rank, I, Hdr,
                  Raw, O, Last, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if O = Target then
                  Make_Entry (C, Index, Raw, Ent, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  Defined := Ent.Defined;
                  return;
               end if;
            end loop;
            return;
         end if;
         --  Choose the last separator key <= target.
         Idx := 0;
         Found := False;
         for I in 0 .. Hdr.Used - 1 loop
            V1_Chunk_Tree.Decode_Entry
              (C.Node, 1, C.S_Off, C.View.Rank, I, Hdr,
               Raw, O, Last, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Less_Or_Equal (O, Target, C.View.Rank) then
               Idx := I;
               Found := True;
            else
               exit;
            end if;
         end loop;
         if not Found then
            return;
         end if;
         V1_Chunk_Tree.Decode_Entry
           (C.Node, 1, C.S_Off, C.View.Rank, Idx, Hdr,
            Raw, O, Last, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if not Raw.Defined then
            return;
         end if;
         Addr := Raw.Addr;
         if Level = 0 then
            Error := Bad_Layout;
            return;
         end if;
         Level := Level - 1;
      end loop;
      end;
   end Find_V1;

   --  ------------------------------------------------------------------
   --  v2 B-tree chunk index
   --  ------------------------------------------------------------------

   procedure BT_Load
     (C     : in out Cursor;
      Addr  : File_Offset;
      Level : Natural;
      NRec  : Natural;
      Error : out Error_Kind)
   is
      E : Error_Kind;
   begin
      Error := Bad_Layout;
      if Addr = 0 or else C.BT.Node_Size > Max_Node_Bytes then
         return;
      end if;
      Read_At (C.H, Addr,
               C.Node (1 .. Buffer_Index (C.BT.Node_Size)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      V2_Btree.Check_Node
        (C.Node, 1, C.BT, C.Lay, Level, NRec, C.S_Off, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.BT_Node_Valid := True;
      Error := None;
   end BT_Load;

   procedure Open_BT (C : in out Cursor; Error : out Error_Kind) is
      E : Error_Kind;
   begin
      Error := Unsupported;
      if C.View.Index_Addr = Undefined_Offset (C.S_Off) then
         return;
      end if;
      Read_At (C.H, C.View.Index_Addr, C.Node (1 .. 128), E);
      if E /= None then
         Error := E;
         return;
      end if;
      V2_Btree.Parse_Header
        (C.Node (1 .. 128), 1, C.S_Off, C.S_Len, C.BT, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if C.BT.Btype /= V2_Btree.Type_Chunk
        and then C.BT.Btype /= V2_Btree.Type_Chunk_Filtered
      then
         Error := Bad_Layout;
         return;
      end if;
      if (C.BT.Btype = V2_Btree.Type_Chunk_Filtered)
        /= C.View.Is_Filtered
      then
         Error := Bad_Layout;
         return;
      end if;
      V2_Btree.Compute_Layout (C.BT, C.S_Off, C.Lay, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.BT_Top := 0;
      if C.BT.Total > 0 then
         if C.BT.Root_NRec > C.Lay.Caps (C.BT.Depth) then
            Error := Bad_Layout;
            return;
         end if;
         C.BT_Top := 1;
         C.BT_Stack (1) :=
           (Addr => C.BT.Root, Level => C.BT.Depth,
            NRec => C.BT.Root_NRec, Pos => 0, Child_Done => False);
      end if;
      Error := None;
   end Open_BT;

   procedure BT_Record
     (C     : Cursor;
      Rec   : Buffer_Index;
      O     : out Dim_Array;
      Raw   : out Chunk_Raw;
      Error : out Error_Kind)
   is
      E : Error_Kind;
   begin
      V2_Btree.Chunk_Record
        (C.Node, Rec, C.BT, C.View.Rank, C.S_Off,
         C.BT.Btype = V2_Btree.Type_Chunk_Filtered, O, Raw, E);
      if E = None then
         for D in 1 .. Dataset.Max_Dims loop
            exit when D > C.View.Rank;
            O (D) := O (D) * C.View.Chunk_Dims (D);
         end loop;
      end if;
      Error := E;
   end BT_Record;

   procedure Next_BT
     (C     : in out Cursor;
      Index : out Unsigned_64;
      Ent : out Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind)
   is
      F     : Frame;
      E     : Error_Kind;
      CA    : File_Offset;
      CN    : Natural;
      CT    : Unsigned_64;
      Rec   : Buffer_Index;
      O     : Dim_Array;
      Raw   : Chunk_Raw;
      Lin   : Unsigned_64;
   begin
      Done := False;
      Error := None;
      Index := 0;
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      loop
         if C.BT_Top = 0 then
            Done := True;
            return;
         end if;
         F := C.BT_Stack (C.BT_Top);
         if F.Level = 0 then
            if F.Pos < F.NRec then
               BT_Load (C, F.Addr, 0, F.NRec, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               V2_Btree.Record_Pos (1, C.BT, F.Pos, Rec, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               BT_Record (C, Rec, O, Raw, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               C.BT_Stack (C.BT_Top).Pos := F.Pos + 1;
               if Raw.Defined then
                  Lin := Dataset.Linear_Index (C.View, O);
                  if Lin >= C.Total then
                     Error := Bad_Layout;
                     return;
                  end if;
                  Make_Entry (C, Lin, Raw, Ent, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  if Ent.Defined then
                     Index := Lin;
                     return;
                  end if;
               end if;
            else
               C.BT_Top := C.BT_Top - 1;
            end if;
         else
            if F.Child_Done then
               if F.Pos < F.NRec then
                  BT_Load (C, F.Addr, F.Level, F.NRec, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  V2_Btree.Record_Pos (1, C.BT, F.Pos, Rec, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  BT_Record (C, Rec, O, Raw, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  C.BT_Stack (C.BT_Top).Pos := F.Pos + 1;
                  C.BT_Stack (C.BT_Top).Child_Done := False;
                  if Raw.Defined then
                     Lin := Dataset.Linear_Index (C.View, O);
                     if Lin >= C.Total then
                        Error := Bad_Layout;
                        return;
                     end if;
                     Make_Entry (C, Lin, Raw, Ent, E);
                     if E /= None then
                        Error := E;
                        return;
                     end if;
                     if Ent.Defined then
                        Index := Lin;
                        return;
                     end if;
                  end if;
               else
                  C.BT_Top := C.BT_Top - 1;
               end if;
            else
               BT_Load (C, F.Addr, F.Level, F.NRec, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if F.Pos > F.NRec then
                  Error := Bad_Layout;
                  return;
               end if;
               V2_Btree.Child_Ptr
                 (C.Node, 1, C.BT, C.Lay, F.Level, F.NRec,
                  F.Pos, C.S_Off, CA, CN, CT, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if CN > V2_Btree.Max_Node_Bytes then
                  Error := Bad_Layout;
                  return;
               end if;
               if C.BT_Top = Max_Depth + 2 then
                  Error := Unsupported;
                  return;
               end if;
               C.BT_Stack (C.BT_Top).Child_Done := True;
               C.BT_Top := C.BT_Top + 1;
               C.BT_Stack (C.BT_Top) :=
                 (Addr => CA, Level => F.Level - 1, NRec => CN,
                  Pos => 0, Child_Done => False);
            end if;
         end if;
      end loop;
   end Next_BT;

   procedure Find_BT
     (C     : in out Cursor;
      Index : Unsigned_64;
      Ent : out Chunk_Entry;
      Defined : out Boolean;
      Error : out Error_Kind)
   is
      Target : constant Dim_Array := Index_To_Origin (C.View, Index);
      A   : File_Offset := C.BT.Root;
      NR  : Natural := C.BT.Root_NRec;
      Lv  : Natural := C.BT.Depth;
      E   : Error_Kind;
      Rec : Buffer_Index;
      O   : Dim_Array;
      Raw : Chunk_Raw;
      Idx : Natural;
      CA  : File_Offset;
      CN  : Natural;
      CT  : Unsigned_64;
   begin
      Ent := (Origin => Target, Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      Defined := False;
      Error := None;
      loop
         BT_Load (C, A, Lv, NR, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Idx := NR;
         for I in 0 .. NR - 1 loop
            V2_Btree.Record_Pos (1, C.BT, I, Rec, E);
            if E /= None then
               Error := E;
               return;
            end if;
            BT_Record (C, Rec, O, Raw, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if O = Target then
               Make_Entry (C, Index, Raw, Ent, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               Defined := Ent.Defined;
               return;
            elsif Less_Than (Target, O, C.View.Rank) then
               Idx := I;
               exit;
            end if;
         end loop;
         if Lv = 0 then
            return;
         end if;
         V2_Btree.Child_Ptr
           (C.Node, 1, C.BT, C.Lay, Lv, NR, Idx, C.S_Off, CA, CN, CT, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if CN > C.Lay.Caps (Lv - 1) then
            Error := Bad_Layout;
            return;
         end if;
         A := CA;
         NR := CN;
         Lv := Lv - 1;
      end loop;
   end Find_BT;

   --  ------------------------------------------------------------------
   --  Fixed Array
   --  ------------------------------------------------------------------

   procedure Open_FA (C : in out Cursor; Error : out Error_Kind) is
      E   : Error_Kind;
      HB  : constant Natural :=
        Fixed_Array.Header_Bytes (C.S_Off, C.S_Len);
      BB  : Natural;
   begin
      Error := Unsupported;
      if C.View.Index_Addr = Undefined_Offset (C.S_Off) then
         return;
      end if;
      Read_At (C.H, C.View.Index_Addr, C.Page (1 .. Buffer_Index (HB)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Fixed_Array.Parse_Header
        (C.Page (1 .. Buffer_Index (HB)), 1, C.S_Off, C.S_Len, C.FA, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if C.FA.Client /= (if C.View.Is_Filtered then 1 else 0) then
         Error := Bad_Layout;
         return;
      end if;
      if C.FA.Max_Entries /= C.Total then
         Error := Unsupported;
         return;
      end if;
      if C.View.Is_Filtered then
         if C.FA.Entry_Size <= C.S_Off + 4 then
            Error := Bad_Layout;
            return;
         end if;
         C.FA_Size_W := C.FA.Entry_Size - C.S_Off - 4;
         if C.FA_Size_W not in 1 .. 8 then
            Error := Bad_Layout;
            return;
         end if;
      else
         if C.FA.Entry_Size /= C.S_Off then
            Error := Bad_Layout;
            return;
         end if;
         C.FA_Size_W := 0;
      end if;
      C.FA_Paged := Fixed_Array.Paged (C.FA);
      C.FA_Page_Entries := Fixed_Array.Page_Entries (C.FA.Page_Bits);
      C.FA_Page_Valid := False;
      C.FA_Page_Idx := 0;
      if C.FA_Paged then
         C.FA_Prefix := Fixed_Array.Prefix_Bytes (C.FA, C.S_Off);
         if C.FA_Prefix = 0 or else C.FA_Prefix > Max_Page_Bytes + 4 then
            Error := Unsupported;
            return;
         end if;
         Read_At (C.H, C.FA.Data_Addr,
                  C.Node (1 .. Buffer_Index (C.FA_Prefix)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         Fixed_Array.Parse_Paged_Prefix
           (C.Node (1 .. Buffer_Index (C.FA_Prefix)), 1, C.S_Off,
            C.FA, C.View.Index_Addr, E);
         if E /= None then
            Error := E;
            return;
         end if;
         C.FA_Block_Valid := False;
      else
         BB := Fixed_Array.Block_Bytes (C.FA, C.S_Off);
         if BB = 0 or else BB > Max_Page_Bytes + 4 then
            Error := Unsupported;
            return;
         end if;
         Read_At (C.H, C.FA.Data_Addr,
                  C.Page (1 .. Buffer_Index (BB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         if not Object_Header.Checksum_OK (C.Page, 1, BB) then
            Error := Bad_Checksum;
            return;
         end if;
         C.FA_Block_Valid := True;
      end if;
      Error := None;
   end Open_FA;

   procedure FA_Find
     (C     : in out Cursor;
      Index : Unsigned_64;
      Raw   : out Chunk_Raw;
      Error : out Error_Kind)
   is
      E      : Error_Kind;
      PE     : constant Unsigned_64 := C.FA_Page_Entries;
      Page   : Unsigned_64;
      PO     : Unsigned_64;
      PB     : Natural;
      Off    : Unsigned_64;
      Pos_At     : Buffer_Index;
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if not C.FA_Paged then
         if not C.FA_Block_Valid then
            Error := Unsupported;
            return;
         end if;
         Pos_At := Buffer_Index
           (7 + C.S_Off + Natural (Index * Unsigned_64 (C.FA.Entry_Size)));
         Fixed_Array.Parse_Entry
           (C.Page, Pos_At, C.S_Off, C.FA_Size_W, C.View.Is_Filtered, Raw, E);
         Error := E;
         return;
      end if;
      if PE = 0 then
         return;
      end if;
      Page := Index / PE;
      Off := Index mod PE;
      if not Fixed_Array.Page_Initialized
        (C.Node, 1, C.S_Off, Page)
      then
         Error := None;
         return;
      end if;
      PB := Fixed_Array.Page_Bytes (C.FA, Page);
      if PB = 0 then
         Error := Unsupported;
         return;
      end if;
      if not (C.FA_Page_Valid and then C.FA_Page_Idx = Page) then
         if PE > Unsigned_64'Last / Unsigned_64 (C.FA.Entry_Size) then
            Error := Bad_Layout;
            return;
         end if;
         if Page > Unsigned_64'Last
           / (PE * Unsigned_64 (C.FA.Entry_Size) + 4)
         then
            Error := Bad_Offset;
            return;
         end if;
         PO := Page * (PE * Unsigned_64 (C.FA.Entry_Size) + 4);
         if PO > Unsigned_64'Last - Unsigned_64 (C.FA_Prefix) - 1
           or else C.FA.Data_Addr
             > Unsigned_64'Last - Unsigned_64 (C.FA_Prefix) - PO
         then
            Error := Bad_Offset;
            return;
         end if;
         Read_At
           (C.H,
            C.FA.Data_Addr + Unsigned_64 (C.FA_Prefix) + PO,
            C.Page (1 .. Buffer_Index (PB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         Fixed_Array.Check_Page
           (C.Page (1 .. Buffer_Index (PB)), 1, PB, E);
         if E /= None then
            Error := E;
            return;
         end if;
         C.FA_Page_Valid := True;
         C.FA_Page_Idx := Page;
      end if;
      Pos_At := Buffer_Index
        (1 + Natural (Off * Unsigned_64 (C.FA.Entry_Size)));
      Fixed_Array.Parse_Entry
        (C.Page, Pos_At, C.S_Off, C.FA_Size_W, C.View.Is_Filtered, Raw, E);
      Error := E;
   end FA_Find;

   procedure Next_FA
     (C     : in out Cursor;
      Index : out Unsigned_64;
      Ent : out Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind)
   is
      Raw : Chunk_Raw;
      E   : Error_Kind;
      I   : Unsigned_64;
   begin
      Done := False;
      Error := None;
      Index := 0;
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      I := C.Next_Idx;
      while I < C.Total loop
         FA_Find (C, I, Raw, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if Raw.Defined then
            Make_Entry (C, I, Raw, Ent, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Ent.Defined then
               C.Next_Idx := I + 1;
               Index := I;
               return;
            end if;
         end if;
         I := I + 1;
      end loop;
      C.Next_Idx := I;
      Done := True;
   end Next_FA;

   --  ------------------------------------------------------------------
   --  Extensible Array
   --  ------------------------------------------------------------------

   function EA_Is_Pow2 (N : Unsigned_64) return Boolean is
     (N >= 1 and then (N and (N - 1)) = 0);

   function EA_Log2 (N : Unsigned_64) return Natural is
      R : Natural := 0;
      V : Unsigned_64 := 1;
   begin
      while V <= N / 2 loop
         V := V * 2;
         R := R + 1;
      end loop;
      return R;
   end EA_Log2;

   function EA_Pow2 (N : Natural) return Unsigned_64 is
      R : Unsigned_64 := 1;
   begin
      if N > 63 then
         return Unsigned_64'Last;
      end if;
      for I in 1 .. N loop
         if R > Unsigned_64'Last / 2 then
            return Unsigned_64'Last;
         end if;
         R := R * 2;
      end loop;
      return R;
   end EA_Pow2;

   procedure EA_Compute
     (Info : Extensible_Array.Header_Info;
      Geo  : out Ea_Geo)
   is
      Min_Bits : Natural;
      Sup_Bits : Natural;
      N        : Natural;
      Start_Idx : Unsigned_64 := 0;
      Start_Dblk : Unsigned_64 := 0;
   begin
      Geo := (Valid => False, Idx_Blk_Elmts => Info.Idx_Blk_Elmts,
              Min_Elmts => Unsigned_64 (Info.Data_Blk_Min_Elmts),
              Page_Nelmts => EA_Pow2 (Info.Max_Dblk_Page_Nelmts_Bits),
              IBlock_NSblks => 0, NBlk_Addrs => 0, NSblk_Addrs => 0,
              Sblk_Count => 0,
              Sblk_NDblks => [others => 0],
              Sblk_Dblk_Nelmts => [others => 0],
              Sblk_Start_Idx => [others => 0],
              Sblk_Start_Dblk => [others => 0]);
      if Info.Data_Blk_Min_Elmts = 0
        or else not EA_Is_Pow2 (Unsigned_64 (Info.Data_Blk_Min_Elmts))
        or else Info.Sup_Blk_Min_Data_Ptrs = 0
        or else not EA_Is_Pow2 (Unsigned_64 (Info.Sup_Blk_Min_Data_Ptrs))
        or else Info.Max_Nelmts_Bits > 32
      then
         return;
      end if;
      Min_Bits := EA_Log2 (Unsigned_64 (Info.Data_Blk_Min_Elmts));
      Sup_Bits := EA_Log2 (Unsigned_64 (Info.Sup_Blk_Min_Data_Ptrs));
      if Info.Max_Nelmts_Bits < Min_Bits then
         return;
      end if;
      N := 1 + Info.Max_Nelmts_Bits - Min_Bits;
      if N > Max_Ea_Super_Blocks then
         return;
      end if;
      if 2 * Sup_Bits > N then
         return;
      end if;
      if 2 * (Info.Sup_Blk_Min_Data_Ptrs - 1) > Max_Ea_Direct_Blocks then
         return;
      end if;
      Geo.IBlock_NSblks := 2 * Sup_Bits;
      Geo.NBlk_Addrs := 2 * (Info.Sup_Blk_Min_Data_Ptrs - 1);
      Geo.NSblk_Addrs := N - Geo.IBlock_NSblks;
      Geo.Sblk_Count := N;
      for U in 0 .. N - 1 loop
         declare
            NDblks : constant Unsigned_64 := EA_Pow2 (U / 2);
            DN : constant Unsigned_64 :=
              EA_Pow2 ((U + 1) / 2 + Min_Bits);
         begin
            if NDblks = Unsigned_64'Last or else DN = Unsigned_64'Last then
               return;
            end if;
            Geo.Sblk_NDblks (U + 1) := NDblks;
            Geo.Sblk_Dblk_Nelmts (U + 1) := DN;
            Geo.Sblk_Start_Idx (U + 1) := Start_Idx;
            Geo.Sblk_Start_Dblk (U + 1) := Start_Dblk;
            if NDblks > Unsigned_64'Last / DN then
               return;
            end if;
            if Start_Idx > Unsigned_64'Last - NDblks * DN then
               return;
            end if;
            if Start_Dblk > Unsigned_64'Last - NDblks then
               return;
            end if;
            Start_Idx := Start_Idx + NDblks * DN;
            Start_Dblk := Start_Dblk + NDblks;
         end;
         if U = N - 1 then
            Geo.Valid := True;
         end if;
      end loop;
      if N = 0 then
         Geo.Valid := True;
      end if;
   end EA_Compute;

   function EA_Index_Bytes
     (Info : Extensible_Array.Header_Info; Geo : Ea_Geo;
      S_Off : Natural) return Natural
   is
      E : constant Unsigned_64 :=
        Unsigned_64 (Info.Idx_Blk_Elmts) * Unsigned_64 (Info.Raw_Elmt_Size);
      A : constant Unsigned_64 :=
        Unsigned_64 (Geo.NBlk_Addrs + Geo.NSblk_Addrs) * Unsigned_64 (S_Off);
   begin
      if E + A + Unsigned_64 (10 + S_Off) > 65_536 then
         return 0;
      end if;
      return Natural (E + A) + 10 + S_Off;
   end EA_Index_Bytes;

   function EA_Sblk_Per (Geo : Ea_Geo; U : Natural) return Natural is
      DN : Unsigned_64;
      NP : Unsigned_64;
   begin
      DN := Geo.Sblk_Dblk_Nelmts (U + 1);
      if DN <= Geo.Page_Nelmts or else Geo.Page_Nelmts = 0 then
         return 0;
      end if;
      NP := DN / Geo.Page_Nelmts;
      return Natural ((NP + 7) / 8);
   end EA_Sblk_Per;

   function EA_Sblk_Total (Geo : Ea_Geo; U : Natural) return Natural is
   begin
      return Natural (Geo.Sblk_NDblks (U + 1)) * EA_Sblk_Per (Geo, U);
   end EA_Sblk_Total;

   function EA_Sblk_Bytes
     (Info : Extensible_Array.Header_Info; Geo : Ea_Geo;
      S_Off : Natural; U : Natural) return Natural
   is
      Prefix : constant Natural :=
        6 + S_Off + Extensible_Array.Block_Offset_Bytes
          (Info.Max_Nelmts_Bits);
      Bits : constant Natural := EA_Sblk_Total (Geo, U);
      Total : constant Unsigned_64 :=
        Unsigned_64 (Prefix + Bits)
        + Geo.Sblk_NDblks (U + 1) * Unsigned_64 (S_Off) + 4;
   begin
      if Total > 65_536 then
         return 0;
      end if;
      return Natural (Total);
   end EA_Sblk_Bytes;

   function EA_Dblk_Prefix
     (Info : Extensible_Array.Header_Info; S_Off : Natural) return Natural is
     (6 + S_Off + Extensible_Array.Block_Offset_Bytes
        (Info.Max_Nelmts_Bits));

   function EA_Dblk_Bytes
     (Info : Extensible_Array.Header_Info; S_Off : Natural;
      N : Unsigned_64) return Natural
   is
      Prefix : constant Natural := EA_Dblk_Prefix (Info, S_Off);
      Raw : constant Unsigned_64 := Unsigned_64 (Info.Raw_Elmt_Size);
   begin
      if N = 0 or else N > Unsigned_64 (Natural'Last) then
         return 0;
      end if;
      if N > Unsigned_64 (Max_Page_Bytes) / Raw then
         return 0;
      end if;
      return Natural (Unsigned_64 (Prefix) + N * Raw + 4);
   end EA_Dblk_Bytes;

   function EA_Page_Bytes
     (Info : Extensible_Array.Header_Info; Geo : Ea_Geo) return Natural is
      Raw : constant Unsigned_64 := Unsigned_64 (Info.Raw_Elmt_Size);
   begin
      if Geo.Page_Nelmts = 0
        or else Geo.Page_Nelmts > Unsigned_64 (Max_Page_Bytes) / Raw
      then
         return 0;
      end if;
      return Natural (Geo.Page_Nelmts * Raw) + 4;
   end EA_Page_Bytes;

   type Ea_Loc is record
      Valid : Boolean;
      In_Index : Boolean;
      Index_Elem : Natural;
      Sblk_Idx : Natural;
      Direct : Boolean;
      Dblk_Slot : Natural;
      Local_Dblk : Natural;
      Offset_In_Dblk : Unsigned_64;
      Dblk_Block_Offset : Unsigned_64;
      Paged : Boolean;
      Page_Index : Unsigned_64;
      Page_Offset : Unsigned_64;
   end record;

   procedure EA_Locate
     (Info : Extensible_Array.Header_Info;
      Geo  : Ea_Geo;
      Index : Unsigned_64;
      L    : out Ea_Loc)
   is
      E, Elmt, DN, Local, Off : Unsigned_64;
      S : Natural;
   begin
      L := (Valid => False, In_Index => False, Index_Elem => 0,
            Sblk_Idx => 0, Direct => False, Dblk_Slot => 0,
            Local_Dblk => 0, Offset_In_Dblk => 0,
            Dblk_Block_Offset => 0, Paged => False,
            Page_Index => 0, Page_Offset => 0);
      if not Geo.Valid then
         return;
      end if;
      if Index < Unsigned_64 (Info.Idx_Blk_Elmts) then
         L.Valid := True;
         L.In_Index := True;
         L.Index_Elem := Natural (Index);
         return;
      end if;
      E := Index - Unsigned_64 (Info.Idx_Blk_Elmts);
      S := EA_Log2 (E / Geo.Min_Elmts + 1);
      if S >= Geo.Sblk_Count then
         return;
      end if;
      Elmt := E - Geo.Sblk_Start_Idx (S + 1);
      DN := Geo.Sblk_Dblk_Nelmts (S + 1);
      if DN = 0 then
         return;
      end if;
      Local := Elmt / DN;
      Off := Elmt mod DN;
      if Local >= Geo.Sblk_NDblks (S + 1)
        or else Local > Unsigned_64 (Natural'Last)
        or else Off > Unsigned_64 (Natural'Last)
      then
         return;
      end if;
      L.Valid := True;
      L.Sblk_Idx := S;
      L.Direct := S < Geo.IBlock_NSblks;
      L.Local_Dblk := Natural (Local);
      L.Offset_In_Dblk := Off;
      if L.Direct then
         L.Dblk_Slot := Natural (Geo.Sblk_Start_Dblk (S + 1) + Local);
         L.Dblk_Block_Offset :=
           Geo.Sblk_Start_Idx (S + 1)
           + (Geo.Sblk_Start_Dblk (S + 1) + Local) * DN;
      else
         L.Dblk_Slot := Natural (Local);
         L.Dblk_Block_Offset := Geo.Sblk_Start_Idx (S + 1) + Local * DN;
      end if;
      L.Paged := DN > Geo.Page_Nelmts;
      if L.Paged and then Geo.Page_Nelmts > 0 then
         L.Page_Index := Off / Geo.Page_Nelmts;
         L.Page_Offset := Off mod Geo.Page_Nelmts;
      end if;
   end EA_Locate;

   function EA_Element_Pos
     (Info : Extensible_Array.Header_Info; S_Off : Natural;
      I : Natural) return Buffer_Index is
     (Buffer_Index (1 + 6 + S_Off + I * Info.Raw_Elmt_Size));

   function EA_Direct_Pos
     (Info : Extensible_Array.Header_Info;
      S_Off : Natural; I : Natural) return Buffer_Index is
     (Buffer_Index (1 + 6 + S_Off
        + Info.Idx_Blk_Elmts * Info.Raw_Elmt_Size + I * S_Off));

   function EA_Super_Pos
     (Info : Extensible_Array.Header_Info; Geo : Ea_Geo;
      S_Off : Natural; I : Natural) return Buffer_Index is
     (Buffer_Index (1 + 6 + S_Off
        + Info.Idx_Blk_Elmts * Info.Raw_Elmt_Size
        + Geo.NBlk_Addrs * S_Off + I * S_Off));

   function EA_Sblk_Dblk_Pos
     (Info : Extensible_Array.Header_Info; Geo : Ea_Geo;
      S_Off : Natural; U : Natural; Local : Natural) return Buffer_Index is
     (Buffer_Index (1 + 6 + S_Off
        + Extensible_Array.Block_Offset_Bytes (Info.Max_Nelmts_Bits)
        + EA_Sblk_Total (Geo, U) + Local * S_Off));

   procedure EA_Load_Super
     (C     : in out Cursor;
      U     : Natural;
      Error : out Error_Kind)
   is
      E    : Error_Kind;
      Slot : constant Natural := U - C.EAG.IBlock_NSblks;
      Addr : Unsigned_64;
      Pos_At   : Buffer_Index;
      BB   : Natural;
   begin
      Error := Bad_Layout;
      if C.EA_Super_Valid and then C.EA_Super_Idx = U then
         Error := None;
         return;
      end if;
      if Slot >= C.EAG.NSblk_Addrs then
         return;
      end if;
      Pos_At := EA_Super_Pos (C.EA, C.EAG, C.S_Off, Slot);
      Addr := Get_Offset_LE (C.Meta, Pos_At, C.S_Off);
      if Addr = Undefined_Offset (C.S_Off) or else Addr = 0 then
         C.EA_Super_Valid := False;
         C.EA_Super_Idx := U;
         Error := None;
         return;
      end if;
      BB := EA_Sblk_Bytes (C.EA, C.EAG, C.S_Off, U);
      if BB = 0 or else BB > Max_Ea_Super_Bytes then
         Error := Unsupported;
         return;
      end if;
      Read_At (C.H, Addr, C.Super (1 .. Buffer_Index (BB)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Extensible_Array.Parse_Super_Block
        (C.Super (1 .. Buffer_Index (BB)), 1, C.S_Off, C.EA.Client,
         C.View.Index_Addr, BB, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.EA_Super_Valid := True;
      C.EA_Super_Idx := U;
      Error := None;
   end EA_Load_Super;

   procedure Open_EA (C : in out Cursor; Error : out Error_Kind) is
      E  : Error_Kind;
      HB : constant Natural :=
        Extensible_Array.Header_Bytes (C.S_Off, C.S_Len);
      IB : Natural;
   begin
      Error := Unsupported;
      if C.View.Index_Addr = Undefined_Offset (C.S_Off) then
         return;
      end if;
      if HB > Max_Ea_Index_Bytes then
         return;
      end if;
      Read_At (C.H, C.View.Index_Addr, C.Meta (1 .. Buffer_Index (HB)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Extensible_Array.Parse_Header
        (C.Meta (1 .. Buffer_Index (HB)), 1, C.S_Off, C.S_Len, C.EA, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if C.EA.Client /= (if C.View.Is_Filtered then 1 else 0) then
         Error := Bad_Layout;
         return;
      end if;
      if C.View.Is_Filtered then
         if C.EA.Raw_Elmt_Size <= C.S_Off + 4
           or else C.EA.Raw_Elmt_Size - C.S_Off - 4 not in 1 .. 8
         then
            Error := Bad_Layout;
            return;
         end if;
      else
         if C.EA.Raw_Elmt_Size /= C.S_Off then
            Error := Bad_Layout;
            return;
         end if;
      end if;
      EA_Compute (C.EA, C.EAG);
      if not C.EAG.Valid then
         Error := Unsupported;
         return;
      end if;
      IB := EA_Index_Bytes (C.EA, C.EAG, C.S_Off);
      if IB = 0 or else IB > Max_Ea_Index_Bytes then
         Error := Unsupported;
         return;
      end if;
      Read_At (C.H, C.EA.Idx_Blk_Addr,
               C.Meta (1 .. Buffer_Index (IB)), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Extensible_Array.Parse_Index_Block
        (C.Meta (1 .. Buffer_Index (IB)), 1, C.S_Off, C.EA.Client,
         C.View.Index_Addr, IB, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.EA_Index_Valid := True;
      C.EA_Super_Valid := False;
      Error := None;
   end Open_EA;

   procedure EA_Find
     (C     : in out Cursor;
      Index : Unsigned_64;
      Raw   : out Chunk_Raw;
      Error : out Error_Kind)
   is
      L      : Ea_Loc;
      E      : Error_Kind;
      Pos_At     : Buffer_Index;
      DAddr  : Unsigned_64;
      Prefix : Natural;
      BB     : Natural;
      PB     : Natural;
      DN     : Unsigned_64;
      Raw_Size : constant Natural := C.EA.Raw_Elmt_Size;
      BO_W   : constant Natural :=
        Extensible_Array.Block_Offset_Bytes (C.EA.Max_Nelmts_Bits);
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if not C.EA_Index_Valid then
         Error := Unsupported;
         return;
      end if;
      EA_Locate (C.EA, C.EAG, Index, L);
      if not L.Valid then
         Error := Unsupported;
         return;
      end if;
      if L.In_Index then
         Pos_At := EA_Element_Pos (C.EA, C.S_Off, L.Index_Elem);
         Extensible_Array.Parse_Entry
           (C.Meta, Pos_At, C.S_Off, Raw_Size, C.View.Is_Filtered, Raw, E);
         Error := E;
         return;
      end if;
      if L.Direct then
         if L.Dblk_Slot >= C.EAG.NBlk_Addrs then
            Error := Bad_Layout;
            return;
         end if;
         Pos_At := EA_Direct_Pos (C.EA, C.S_Off, L.Dblk_Slot);
         DAddr := Get_Offset_LE (C.Meta, Pos_At, C.S_Off);
      else
         EA_Load_Super (C, L.Sblk_Idx, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if not C.EA_Super_Valid or else C.EA_Super_Idx /= L.Sblk_Idx then
            Error := None;
            return;
         end if;
         if L.Paged and then C.EAG.Page_Nelmts > 0 then
            declare
               NP : constant Unsigned_64 :=
                 C.EAG.Sblk_Dblk_Nelmts (L.Sblk_Idx + 1)
                 / C.EAG.Page_Nelmts;
               Bit : constant Unsigned_64 :=
                 Unsigned_64 (L.Local_Dblk) * NP + L.Page_Index;
               Per : constant Natural := EA_Sblk_Per (C.EAG, L.Sblk_Idx);
               Off : constant Natural := Natural (Bit / 8);
               Mask : constant Unsigned_8 :=
                 Shift_Right (Unsigned_8 (16#80#), Natural (Bit mod 8));
               Base : constant Buffer_Index :=
                 Buffer_Index (1 + 6 + C.S_Off + BO_W);
            begin
               if Per = 0 then
                  Error := Unsupported;
                  return;
               end if;
               if (C.Super (Base + Off) and Mask) = 0 then
                  Error := None;
                  return;
               end if;
            end;
         end if;
         Pos_At := EA_Sblk_Dblk_Pos (C.EA, C.EAG, C.S_Off, L.Sblk_Idx,
                                 L.Local_Dblk);
         DAddr := Get_Offset_LE (C.Super, Pos_At, C.S_Off);
      end if;
      if DAddr = Undefined_Offset (C.S_Off) or else DAddr = 0 then
         Error := None;
         return;
      end if;

      DN := C.EAG.Sblk_Dblk_Nelmts (L.Sblk_Idx + 1);
      Prefix := EA_Dblk_Prefix (C.EA, C.S_Off);
      if L.Paged then
         BB := Prefix + 4;
         if BB > Max_Page_Bytes + 4 then
            Error := Unsupported;
            return;
         end if;
         Read_At (C.H, DAddr, C.Page (1 .. Buffer_Index (BB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         declare
            BO : Unsigned_64;
         begin
            Extensible_Array.Parse_Data_Block
              (C.Page (1 .. Buffer_Index (BB)), 1, C.S_Off, C.EA.Client,
               C.View.Index_Addr, BB, True, BO_W, BO, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if BO /= L.Dblk_Block_Offset then
               Error := Bad_Layout;
               return;
            end if;
         end;
         PB := EA_Page_Bytes (C.EA, C.EAG);
         if PB = 0 then
            Error := Unsupported;
            return;
         end if;
         if L.Page_Index > Unsigned_64'Last / Unsigned_64 (PB) then
            Error := Bad_Offset;
            return;
         end if;
         declare
            POff : constant Unsigned_64 := L.Page_Index * Unsigned_64 (PB);
         begin
            if POff > Unsigned_64'Last - Unsigned_64 (BB)
              or else DAddr > Unsigned_64'Last - Unsigned_64 (BB) - POff
            then
               Error := Bad_Offset;
               return;
            end if;
            Read_At
              (C.H, DAddr + Unsigned_64 (BB) + POff,
               C.Page (1 .. Buffer_Index (PB)), E);
         end;
         if E /= None then
            Error := E;
            return;
         end if;
         if not Object_Header.Checksum_OK (C.Page, 1, PB) then
            Error := Bad_Checksum;
            return;
         end if;
         Pos_At := Buffer_Index
           (1 + Natural (L.Page_Offset * Unsigned_64 (Raw_Size)));
         Extensible_Array.Parse_Entry
           (C.Page, Pos_At, C.S_Off, Raw_Size, C.View.Is_Filtered, Raw, E);
         Error := E;
         return;
      else
         BB := EA_Dblk_Bytes (C.EA, C.S_Off, DN);
         if BB = 0 or else BB > Max_Page_Bytes + 4 then
            Error := Unsupported;
            return;
         end if;
         Read_At (C.H, DAddr, C.Page (1 .. Buffer_Index (BB)), E);
         if E /= None then
            Error := E;
            return;
         end if;
         declare
            BO : Unsigned_64;
         begin
            Extensible_Array.Parse_Data_Block
              (C.Page (1 .. Buffer_Index (BB)), 1, C.S_Off, C.EA.Client,
               C.View.Index_Addr, BB, False, BO_W, BO, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if BO /= L.Dblk_Block_Offset then
               Error := Bad_Layout;
               return;
            end if;
         end;
         Pos_At := Buffer_Index
           (Prefix + 1 + Natural (L.Offset_In_Dblk * Unsigned_64 (Raw_Size)));
         Extensible_Array.Parse_Entry
           (C.Page, Pos_At, C.S_Off, Raw_Size, C.View.Is_Filtered, Raw, E);
         Error := E;
         return;
      end if;
   end EA_Find;

   procedure Next_EA
     (C     : in out Cursor;
      Index : out Unsigned_64;
      Ent   : out Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind)
   is
      Raw : Chunk_Raw;
      E   : Error_Kind;
      I   : Unsigned_64;
   begin
      Done := False;
      Error := None;
      Index := 0;
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
              Stored_Size => 0, Filter_Mask => 0, Defined => False);
      I := C.Next_Idx;
      while I < C.Total loop
         EA_Find (C, I, Raw, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if Raw.Defined then
            Make_Entry (C, I, Raw, Ent, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Ent.Defined then
               C.Next_Idx := I + 1;
               Index := I;
               return;
            end if;
         end if;
         I := I + 1;
      end loop;
      C.Next_Idx := I;
      Done := True;
   end Next_EA;

   --  ------------------------------------------------------------------
   --  Single, implicit
   --  ------------------------------------------------------------------

   procedure Single_Find
     (C     : Cursor;
      Index : Unsigned_64;
      Raw   : out Chunk_Raw;
      Error : out Error_Kind)
   is
      A : constant Unsigned_64 := C.View.Index_Addr;
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := None;
      if Index /= 0 then
         Error := Not_Found;
         return;
      end if;
      if A = 0 or else A = Undefined_Offset (C.S_Off) then
         return;
      end if;
      Raw.Addr := A;
      Raw.Stored_Size := C.View.Single_Stored;
      Raw.Defined := True;
   end Single_Find;

   procedure Implicit_Find
     (C     : Cursor;
      Index : Unsigned_64;
      Raw   : out Chunk_Raw;
      Error : out Error_Kind)
   is
      A : constant Unsigned_64 := C.View.Index_Addr;
      B : constant Unsigned_64 := C.View.Chunk_Bytes;
   begin
      Raw := (Addr => 0, Stored_Size => 0, Filter_Mask => 0,
              Defined => False);
      Error := Bad_Layout;
      if Index > Unsigned_64'Last / B then
         return;
      end if;
      if A > Unsigned_64'Last - Index * B then
         Error := Bad_Offset;
         return;
      end if;
      Raw.Addr := A + Index * B;
      Raw.Stored_Size := B;
      Raw.Defined := Raw.Addr /= 0;
      Error := None;
   end Implicit_Find;

   --  ------------------------------------------------------------------
   --  Public operations
   --  ------------------------------------------------------------------

   procedure Open
     (H     : Stream_File.Handle;
      View  : Dataset.Dataset_View;
      S_Off : Natural;
      S_Len : Natural;
      Cur   : out Cursor;
      Error : out Error_Kind)
   is
      E : Error_Kind;
   begin
      Cur :=
        (H => H, View => View, S_Off => S_Off, S_Len => S_Len,
         Total => View.Chunk_Count, Kind => View.Chunk_Index,
         Next_Idx => 0, Started => False,
         V1_Top => 0,
         V1_Stack => [others =>
           (Addr => 0, Level => 0, NRec => 0, Pos => 0,
            Child_Done => False)],
         V1_Node_Addr => 0, V1_Node_Valid => False,
         BT => (Btype => 0, Node_Size => 12, Rec_Size => 1,
                Depth => 0, Root => 0, Root_NRec => 0, Total => 0),
         Lay => (Caps => [others => 0], Total_Caps => [others => 0],
                 NRec_W => [others => 0], Total_W => [others => 0]),
         BT_Top => 0,
         BT_Stack => [others =>
           (Addr => 0, Level => 0, NRec => 0, Pos => 0,
            Child_Done => False)],
         BT_Node_Valid => False,
         FA => (Client => 0, Entry_Size => 0, Page_Bits => 0,
                Max_Entries => 0, Data_Addr => 0),
         FA_Paged => False, FA_Prefix => 0, FA_Page_Entries => 0,
         FA_Size_W => 0, FA_Block_Valid => False,
         FA_Page_Valid => False, FA_Page_Idx => 0,
         EA => (Client => 0, Raw_Elmt_Size => 0, Max_Nelmts_Bits => 0,
                Idx_Blk_Elmts => 0, Data_Blk_Min_Elmts => 0,
                Sup_Blk_Min_Data_Ptrs => 0,
                Max_Dblk_Page_Nelmts_Bits => 0, Idx_Blk_Addr => 0),
         EAG => (Valid => False, Idx_Blk_Elmts => 0, Min_Elmts => 0,
                 Page_Nelmts => 0, IBlock_NSblks => 0, NBlk_Addrs => 0,
                 NSblk_Addrs => 0, Sblk_Count => 0,
                 Sblk_NDblks => [others => 0],
                 Sblk_Dblk_Nelmts => [others => 0],
                 Sblk_Start_Idx => [others => 0],
                 Sblk_Start_Dblk => [others => 0]),
         EA_Index_Valid => False, EA_Super_Valid => False,
         EA_Super_Idx => 0,
         Node => [others => 0], Page => [others => 0],
         Meta => [others => 0], Super => [others => 0]);
      Error := Bad_Layout;
      if not View.Is_Chunked
        or else View.Rank not in 1 .. Dataset.Max_Dims
        or else View.Chunk_Count = 0
        or else S_Off not in 2 | 4 | 8
        or else S_Len not in 2 | 4 | 8
      then
         Error := Unsupported;
         return;
      end if;

      case View.Chunk_Index is
         when Dataset.Index_Single | Dataset.Index_Implicit =>
            Error := None;
         when Dataset.Index_V1_Btree =>
            Open_V1 (Cur, E);
            Error := E;
         when Dataset.Index_Fixed_Array =>
            Open_FA (Cur, E);
            Error := E;
         when Dataset.Index_Extensible_Array =>
            Open_EA (Cur, E);
            Error := E;
         when Dataset.Index_V2_Btree =>
            Open_BT (Cur, E);
            Error := E;
         when others =>
            Error := Unsupported;
      end case;
   end Open;

   procedure Next_Chunk
     (Cur   : in out Cursor;
      Index : out Unsigned_64;
      Ent : out Chunk_Entry;
      Done  : out Boolean;
      Error : out Error_Kind)
   is
      E : Error_Kind;
      Raw : Chunk_Raw;
   begin
      Done := False;
      Error := None;
      Index := 0;
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      case Cur.Kind is
         when Dataset.Index_Single =>
            if Cur.Started or else Cur.Total = 0 then
               Done := True;
               return;
            end if;
            Single_Find (Cur, 0, Raw, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Make_Entry (Cur, 0, Raw, Ent, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Cur.Started := True;
            Index := 0;
         when Dataset.Index_Implicit =>
            if Cur.Next_Idx >= Cur.Total then
               Done := True;
               return;
            end if;
            Implicit_Find (Cur, Cur.Next_Idx, Raw, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Make_Entry (Cur, Cur.Next_Idx, Raw, Ent, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Index := Cur.Next_Idx;
            Cur.Next_Idx := Cur.Next_Idx + 1;
         when Dataset.Index_V1_Btree =>
            Next_V1 (Cur, Index, Ent, Done, E);
            Error := E;
         when Dataset.Index_Fixed_Array =>
            Next_FA (Cur, Index, Ent, Done, E);
            Error := E;
         when Dataset.Index_Extensible_Array =>
            Next_EA (Cur, Index, Ent, Done, E);
            Error := E;
         when Dataset.Index_V2_Btree =>
            Next_BT (Cur, Index, Ent, Done, E);
            Error := E;
         when others =>
            Done := True;
      end case;
   end Next_Chunk;

   procedure Find_Chunk
     (Cur     : in out Cursor;
      Index   : Unsigned_64;
      Ent   : out Chunk_Entry;
      Defined : out Boolean;
      Error   : out Error_Kind)
   is
      Raw : Chunk_Raw;
      E   : Error_Kind;
   begin
      Ent := (Origin => [others => 0], Logical_Bytes => 0, Addr => 0,
                Stored_Size => 0, Filter_Mask => 0, Defined => False);
      Defined := False;
      Error := None;
      if Index >= Cur.Total then
         Error := Not_Found;
         return;
      end if;
      case Cur.Kind is
         when Dataset.Index_Single =>
            Single_Find (Cur, Index, Raw, E);
         when Dataset.Index_Implicit =>
            Implicit_Find (Cur, Index, Raw, E);
         when Dataset.Index_V1_Btree =>
            Find_V1 (Cur, Index, Ent, Defined, E);
            Error := E;
            return;
         when Dataset.Index_Fixed_Array =>
            FA_Find (Cur, Index, Raw, E);
         when Dataset.Index_Extensible_Array =>
            EA_Find (Cur, Index, Raw, E);
         when Dataset.Index_V2_Btree =>
            Find_BT (Cur, Index, Ent, Defined, E);
            Error := E;
            return;
         when others =>
            E := Unsupported;
      end case;
      if E /= None then
         Error := E;
         return;
      end if;
      Make_Entry (Cur, Index, Raw, Ent, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Defined := Ent.Defined;
   end Find_Chunk;

end Hdf5_Spot.Chunks;
