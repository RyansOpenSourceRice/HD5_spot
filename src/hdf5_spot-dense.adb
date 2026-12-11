--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Hdf5_Spot.Attributes;
with Hdf5_Spot.Links;
package body Hdf5_Spot.Dense is

   use Hdf5_Spot.Stream_File;

   subtype ST is Hdf5_Spot.V2_Btree.Header;
   subtype W is Hdf5_Spot.V2_Btree.Layout;

   function Undefined_Offset (S_Off : Natural) return Unsigned_64 is
     (case S_Off is
         when 2 => 16#FFFF#,
         when 4 => 16#FFFF_FFFF#,
         when others => Unsigned_64'Last);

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

   --  ------------------------------------------------------------------
   --  Header loading
   --  ------------------------------------------------------------------

   procedure Load_Common
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      C          : out Common;
      Total      : out Unsigned_64;
      Error      : out Error_Kind)
   is
      Buf : Byte_Buffer (1 .. 512) := [others => 0];
      HB  : constant Natural := Hdf5_Spot.V2_Btree.Header_Bytes (S_Off, S_Len);
      E   : Error_Kind;
   begin
      Total := 0;
      C := (Heap => (Id_Len => 1, Filter_Len => 0, Flags => 0,
                     Max_Managed => 1, Huge_Btree => 0, Num_Managed => 0,
                     Num_Huge => 0, Num_Tiny => 0, Width => 1,
                     Start_Size => 1, Max_Direct => 1, Max_Bits => 1,
                     Root_Addr => 0, Root_Rows => 0),
            Tree => (Btype => 0, Node_Size => 12, Rec_Size => 1,
                     Depth => 0, Root => 0, Root_NRec => 0, Total => 0),
            Layout => (Caps => [others => 0],
                       Total_Caps => [others => 0],
                       NRec_W => [others => 0],
                       Total_W => [others => 0]),
            Heap_Addr => Heap_Addr, S_Off => S_Off, S_Len => S_Len,
            Stack => [others => (Addr => 0, Level => 0, NRec => 0,
                                 Pos => 0, Child_Done => False)],
            Top => 0, Done => True,
            Node => [others => 0], Node_At => 0, Node_Valid => False,
            Cache => (Addrs => [others => 0], N => 0));
      Error := Bad_Layout;

      if not (S_Off in 2 | 4 | 8) or else not (S_Len in 2 | 4 | 8) then
         Error := Bad_Version;
         return;
      end if;

      --  FRHP header.
      Read_Exact
        (H, Heap_Addr, Buf (1 .. 256),
         Hdf5_Spot.Fractal_Heap.Header_Bytes (0, S_Len), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.Fractal_Heap.Parse_Header
        (Buf (1 .. 256), 1, S_Off, S_Len, C.Heap, E);
      if E /= None then
         Error := E;
         return;
      end if;

      --  BTHD header.
      if Btree_Addr = Undefined_Offset (S_Off) then
         Error := Bad_Layout;
         return;
      end if;
      Read_Exact (H, Btree_Addr, Buf (1 .. 128), HB, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Parse_Header
        (Buf (1 .. 128), 1, S_Off, S_Len, C.Tree, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Compute_Layout (C.Tree, S_Off, C.Layout, E);
      if E /= None then
         Error := E;
         return;
      end if;

      Total := C.Tree.Total;
      if C.Tree.Total = 0 then
         C.Done := True;
         C.Top := 0;
         Error := None;
         return;
      end if;
      if C.Tree.Root_NRec > C.Layout.Caps (C.Tree.Depth) then
         Error := Bad_Layout;
         return;
      end if;

      C.Top := 1;
      C.Stack (1) := (Addr => C.Tree.Root, Level => C.Tree.Depth,
                      NRec => C.Tree.Root_NRec, Pos => 0,
                      Child_Done => False);
      C.Done := False;
      Error := None;
   end Load_Common;

   procedure Load_Node
     (H     : Handle;
      C     : in out Common;
      Addr  : File_Offset;
      Level : Natural;
      NRec  : Natural;
      Error : out Error_Kind)
   is
      E : Error_Kind;
   begin
      Error := Io_Error;
      if Level > C.Tree.Depth then
         Error := Bad_Layout;
         return;
      end if;
      if NRec > C.Layout.Caps (Level) then
         Error := Bad_Layout;
         return;
      end if;
      if C.Node_Valid and then C.Node_At = Addr then
         Error := None;
         return;
      end if;
      if Addr = Undefined_Offset (C.S_Off) then
         Error := Bad_Offset;
         return;
      end if;
      Read_Exact
        (H, Addr, C.Node, C.Tree.Node_Size, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Check_Node
        (C.Node, C.Node'First, C.Tree, C.Layout, Level, NRec,
         C.S_Off, E);
      if E /= None then
         Error := E;
         return;
      end if;
      C.Node_At := Addr;
      C.Node_Valid := True;
      Error := None;
   end Load_Node;

   --  ------------------------------------------------------------------
   --  Heap object access
   --  ------------------------------------------------------------------

   procedure Verify_Direct_Block
     (H          : Handle;
      C          : in out Common;
      Block_Addr : File_Offset;
      Block_Base : Unsigned_64;
      Block_Size : Unsigned_64;
      Data_Start : out Natural;
      Error      : out Error_Kind)
   is
      Buf : Byte_Buffer (1 .. Buffer_Index (Max_Block_Bytes)) :=
        [others => 0];
      HB  : constant Natural :=
        Hdf5_Spot.Fractal_Heap.Direct_Header_Bytes (C.Heap, C.S_Off);
      E   : Error_Kind;
   begin
      Data_Start := 0;
      Error := Bad_Layout;
      if Block_Size < Unsigned_64 (HB) + 1
        or else Block_Size > Unsigned_64 (Max_Block_Bytes)
      then
         Error := Unsupported;
         return;
      end if;

      --  Fast path: this block was already verified.
      for I in 1 .. C.Cache.N loop
         if C.Cache.Addrs (I) = Block_Addr then
            Data_Start := HB;
            Error := None;
            return;
         end if;
      end loop;

      Read_Exact
        (H, Block_Addr, Buf, Natural (Block_Size), E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.Fractal_Heap.Parse_Direct_Block
        (Buf, 1, C.Heap, C.S_Off, C.Heap_Addr, Block_Base,
         Natural (Block_Size), Data_Start, E);
      if E /= None then
         Error := E;
         return;
      end if;
      --  Validate that the parsed header lies inside the block and
      --  matches the expected fixed prefix size.
      if Data_Start /= Buffer_Index (HB + 1) then
         Error := Bad_Layout;
         return;
      end if;
      Data_Start := HB;

      if C.Cache.N < C.Cache.Addrs'Last then
         C.Cache.N := C.Cache.N + 1;
         C.Cache.Addrs (C.Cache.N) := Block_Addr;
      else
         C.Cache.Addrs (1) := Block_Addr;
      end if;
      Error := None;
   end Verify_Direct_Block;

   procedure Locate_Managed
     (H      : Handle;
      C      : in out Common;
      Off    : Unsigned_64;
      Length : Unsigned_64;
      Addr   : out File_Offset;
      Error  : out Error_Kind)
   is
      Buf       : Byte_Buffer (1 .. Buffer_Index (Max_Block_Bytes)) :=
        [others => 0];
      Block_Addr : File_Offset;
      Block_Base : Unsigned_64;
      Block_Size : Unsigned_64;
      Rows       : Natural;
      Level      : Natural := 0;
      Row        : Natural;
      Col        : Natural;
      Is_Direct  : Boolean;
      Child_Base : Unsigned_64;
      Child_Size : Unsigned_64;
      Direct_N   : Natural;
      Indir_N    : Natural;
      Children_At : Buffer_Index;
      Index      : Natural;
      Data_Start : Natural;
      IB         : Natural;
      E          : Error_Kind;
   begin
      Addr := 0;
      Error := Bad_Layout;

      if C.Heap.Root_Rows = 0 then
         if Off >= C.Heap.Start_Size then
            Error := Bad_Offset;
            return;
         end if;
         Block_Addr := File_Offset (C.Heap.Root_Addr);
         Block_Base := 0;
         Block_Size := C.Heap.Start_Size;
      else
         Block_Addr := File_Offset (C.Heap.Root_Addr);
         Block_Base := 0;
         Rows := C.Heap.Root_Rows;
         Level := 0;
         loop
            pragma Loop_Variant (Decreases => Max_Depth - Level);
            IB := Hdf5_Spot.Fractal_Heap.Indirect_Header_Bytes
              (C.Heap, Rows, C.S_Off);
            if IB > Max_Block_Bytes then
               Error := Unsupported;
               return;
            end if;
            Read_Exact (H, Block_Addr, Buf, IB, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Hdf5_Spot.Fractal_Heap.Parse_Indirect_Block
              (Buf, 1, C.Heap, C.S_Off, C.Heap_Addr, Block_Base,
               Rows, Direct_N, Indir_N, Children_At, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Hdf5_Spot.Fractal_Heap.Child_For_Offset
              (C.Heap, Off, Block_Base, Rows, Row, Col, Is_Direct,
               Child_Base, Child_Size, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Is_Direct then
               Index := Row * C.Heap.Width + Col;
            else
               Index := Direct_N
                 + (Row - Hdf5_Spot.Fractal_Heap.Max_Direct_Rows (C.Heap))
                   * C.Heap.Width + Col;
            end if;
            if Index >= Direct_N + Indir_N then
               Error := Bad_Layout;
               return;
            end if;
            if Is_Direct then
               Block_Addr := File_Offset
                 (Hdf5_Spot.Fractal_Heap.Indirect_Child
                   (Buf, Children_At, Direct_N, Index, C.S_Off));
               Block_Base := Child_Base;
               Block_Size := Child_Size;
               exit;
            else
               Block_Addr := File_Offset
                 (Hdf5_Spot.Fractal_Heap.Indirect_Child
                   (Buf, Children_At, Direct_N, Index, C.S_Off));
               Block_Base := Child_Base;
               Rows := Hdf5_Spot.Fractal_Heap.Rows_For_Size
                 (C.Heap, Child_Size);
               Level := Level + 1;
               if Level > Max_Depth then
                  Error := Unsupported;
                  return;
               end if;
            end if;
         end loop;
      end if;

      if Block_Addr = 0
        or else Block_Addr = File_Offset'Last
      then
         Error := Bad_Offset;
         return;
      end if;
      if Off < Block_Base
        or else Off - Block_Base >= Block_Size
        or else Length > Block_Size - (Off - Block_Base)
      then
         Error := Bad_Offset;
         return;
      end if;

      Verify_Direct_Block
        (H, C, Block_Addr, Block_Base, Block_Size, Data_Start, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Block_Base > File_Offset'Last - Block_Addr then
         Error := Bad_Offset;
         return;
      end if;
      if Off - Block_Base < Unsigned_64 (Data_Start) then
         Error := Bad_Offset;
         return;
      end if;
      declare
         Obj_Addr : constant File_Offset :=
           Block_Addr + File_Offset (Off - Block_Base);
      begin
         if Obj_Addr > File_Offset'Last - Length then
            Error := Bad_Offset;
            return;
         end if;
         Addr := Obj_Addr;
      end;
      Error := None;
   end Locate_Managed;

   procedure Search_Huge
     (H     : Handle;
      C     : in Common;
      Key   : Unsigned_64;
      Addr  : out File_Offset;
      Len   : out Unsigned_64;
      Error : out Error_Kind)
   is
      Buf  : Byte_Buffer (1 .. 512) := [others => 0];
      Hd   : ST;
      Lay  : W;
      Node : Byte_Buffer (1 .. Buffer_Index
        (Hdf5_Spot.V2_Btree.Max_Node_Bytes)) := [others => 0];
      HB   : constant Natural :=
        Hdf5_Spot.V2_Btree.Header_Bytes (C.S_Off, C.S_Len);
      A    : File_Offset;
      NR   : Natural;
      Lv   : Natural;
      Idx  : Natural;
      Rec  : Buffer_Index;
      HA   : File_Offset;
      HL   : Unsigned_64;
      HI   : Unsigned_64;
      E    : Error_Kind;
      Found : Boolean;
   begin
      Addr := 0;
      Len := 0;
      Error := Bad_Layout;
      if C.Heap.Huge_Btree = Undefined_Offset (C.S_Off) then
         Error := Bad_Offset;
         return;
      end if;
      Read_Exact (H, File_Offset (C.Heap.Huge_Btree), Buf, HB, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Parse_Header
        (Buf (1 .. 128), 1, C.S_Off, C.S_Len, Hd, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Hd.Btype /= Hdf5_Spot.V2_Btree.Type_Huge_Indirect then
         Error := Unsupported;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Compute_Layout (Hd, C.S_Off, Lay, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Hd.Total = 0 then
         Error := Not_Found;
         return;
      end if;
      A := Hd.Root;
      NR := Hd.Root_NRec;
      Lv := Hd.Depth;
      if NR > Lay.Caps (Lv) then
         Error := Bad_Layout;
         return;
      end if;
      loop
         Read_Exact (H, A, Node, Hd.Node_Size, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Hdf5_Spot.V2_Btree.Check_Node
           (Node, 1, Hd, Lay, Lv, NR, C.S_Off, E);
         if E /= None then
            Error := E;
            return;
         end if;
         Found := False;
         for I in 0 .. NR - 1 loop
            Hdf5_Spot.V2_Btree.Record_Pos (1, Hd, I, Rec, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Hdf5_Spot.V2_Btree.Huge_Record
              (Node, Rec, Hd, C.S_Off, C.S_Len, HA, HL, HI, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if HI = Key then
               Addr := HA;
               Len := HL;
               Error := None;
               return;
            end if;
            if HI > Key then
               Found := True;
               Idx := I;
               exit;
            end if;
         end loop;
         if Lv = 0 then
            Error := Not_Found;
            return;
         end if;
         if not Found then
            Idx := NR;
         end if;
         declare
            CN : Natural;
            CT : Unsigned_64;
            CA : File_Offset;
         begin
            Hdf5_Spot.V2_Btree.Child_Ptr
              (Node, 1, Hd, Lay, Lv, NR, Idx, C.S_Off,
               CA, CN, CT, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if CN > Lay.Caps (Lv - 1) then
               Error := Bad_Layout;
               return;
            end if;
            A := CA;
            NR := CN;
            Lv := Lv - 1;
         end;
      end loop;
   end Search_Huge;

   procedure Read_Object
     (H     : Handle;
      C     : in out Common;
      Id    : Byte_Buffer;
      Buf   : out Byte_Buffer;
      Len   : out Natural;
      Error : out Error_Kind)
   is
      Kind    : Hdf5_Spot.Fractal_Heap.Id_Kind;
      Off     : Unsigned_64;
      OLen    : Unsigned_64;
      Data_At : Buffer_Index;
      E       : Error_Kind;
      Obj_Addr : File_Offset;
      Take     : Natural;
   begin
      Len := 0;
      Error := Bad_Layout;
      Hdf5_Spot.Fractal_Heap.Decode_Id
        (Id, C.Heap, C.S_Off, C.S_Len, Kind, Off, OLen, Data_At, E);
      if E /= None then
         Error := E;
         return;
      end if;

      case Kind is
         when Hdf5_Spot.Fractal_Heap.Tiny =>
            if OLen > Unsigned_64 (Buf'Length) then
               Take := Buf'Length;
            else
               Take := Natural (OLen);
            end if;
            for I in 0 .. Take - 1 loop
               Buf (Buf'First + Buffer_Index (I + 1) - 1) :=
                  Id (Data_At + Buffer_Index (I + 1) - 1);
            end loop;
            Len := Take;
            Error := None;
            return;

         when Hdf5_Spot.Fractal_Heap.Managed =>
            if OLen > Unsigned_64 (Buf'Length) then
               Take := Buf'Length;
            else
               Take := Natural (OLen);
            end if;
            Locate_Managed (H, C, Off, OLen, Obj_Addr, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Read_Exact (H, Obj_Addr, Buf, Take, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Len := Take;
            Error := None;
            return;

         when Hdf5_Spot.Fractal_Heap.Huge_Direct =>
            if OLen > Unsigned_64 (Buf'Length) then
               Take := Buf'Length;
            else
               Take := Natural (OLen);
            end if;
            Read_Exact (H, File_Offset (Off), Buf, Take, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Len := Take;
            Error := None;
            return;

         when Hdf5_Spot.Fractal_Heap.Huge_Indirect =>
            Search_Huge (H, C, Off, Obj_Addr, OLen, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if OLen > Unsigned_64 (Buf'Length) then
               Take := Buf'Length;
            else
               Take := Natural (OLen);
            end if;
            Read_Exact (H, Obj_Addr, Buf, Take, E);
            if E /= None then
               Error := E;
               return;
            end if;
            Len := Take;
            Error := None;
            return;
      end case;
   end Read_Object;

   --  ------------------------------------------------------------------
   --  B-tree traversal
   --  ------------------------------------------------------------------

   procedure Next_Record
     (H      : Handle;
      C      : in out Common;
      Rec_At : out Buffer_Index;
      Error  : out Error_Kind)
   is
      F   : Frame;
      E   : Error_Kind;
      CA  : File_Offset;
      CN  : Natural;
      CT  : Unsigned_64;
   begin
      Rec_At := C.Node'First;
      Error := Bad_Layout;
      loop
         if C.Top = 0 then
            Error := Not_Found;
            return;
         end if;
         F := C.Stack (C.Top);

         if F.Level = 0 then
            if F.Pos < F.NRec then
               Load_Node (H, C, F.Addr, 0, F.NRec, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               Hdf5_Spot.V2_Btree.Record_Pos
                 (1, C.Tree, F.Pos, Rec_At, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               C.Stack (C.Top).Pos := F.Pos + 1;
               Error := None;
               return;
            else
               C.Top := C.Top - 1;
            end if;
         else
            if F.Child_Done then
               if F.Pos < F.NRec then
                  Load_Node (H, C, F.Addr, F.Level, F.NRec, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  Hdf5_Spot.V2_Btree.Record_Pos
                    (1, C.Tree, F.Pos, Rec_At, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  C.Stack (C.Top).Pos := F.Pos + 1;
                  C.Stack (C.Top).Child_Done := False;
                  Error := None;
                  return;
               else
                  C.Top := C.Top - 1;
               end if;
            else
               Load_Node (H, C, F.Addr, F.Level, F.NRec, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if F.Pos > F.NRec then
                  Error := Bad_Layout;
                  return;
               end if;
               Hdf5_Spot.V2_Btree.Child_Ptr
                 (C.Node, 1, C.Tree, C.Layout, F.Level, F.NRec,
                  F.Pos, C.S_Off, CA, CN, CT, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if CN > Hdf5_Spot.V2_Btree.Max_Node_Bytes then
                  Error := Bad_Layout;
                  return;
               end if;
               if C.Top = Max_Stack then
                  Error := Unsupported;
                  return;
               end if;
               C.Stack (C.Top).Child_Done := True;
               C.Top := C.Top + 1;
               C.Stack (C.Top) :=
                 (Addr => CA, Level => F.Level - 1, NRec => CN,
                  Pos => 0, Child_Done => False);
            end if;
         end if;
      end loop;
   end Next_Record;

   --  ------------------------------------------------------------------
   --  Link stream
   --  ------------------------------------------------------------------

   procedure Open_Links
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      C          : out Link_Cursor;
      Total      : out Unsigned_64;
      Error      : out Error_Kind)
   is
      E : Error_Kind;
   begin
      Load_Common (H, Heap_Addr, Btree_Addr, S_Off, S_Len,
                   C.C, Total, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if C.C.Tree.Btype /= Hdf5_Spot.V2_Btree.Type_Link_Name then
         Error := Bad_Layout;
         return;
      end if;
      if C.C.Tree.Rec_Size /= 4 + C.C.Heap.Id_Len then
         Error := Bad_Layout;
         return;
      end if;
      Error := None;
   end Open_Links;

   procedure Next_Link
     (H      : Handle;
      C      : in out Link_Cursor;
      Name   : out String;
      Len    : out Natural;
      Target : out File_Offset;
      Error  : out Error_Kind)
   is
      Obj   : Byte_Buffer (1 .. Buffer_Index (Max_Object_Prefix)) :=
        [others => 0];
      Id    : Byte_Buffer (1 .. C.C.Heap.Id_Len) := [others => 0];
      Rec   : Buffer_Index;
      Hash  : Unsigned_32;
      Id_Pos : Buffer_Index;
      OL    : Natural;
      E     : Error_Kind;
   begin
      Len := 0;
      Target := 0;
      for I in Name'Range loop
         Name (I) := ' ';
      end loop;
      Error := Bad_Layout;

      Next_Record (H, C.C, Rec, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Link_Name_Record
        (C.C.Node, Rec, C.C.Tree, C.C.Heap.Id_Len, Hash, Id_Pos, E);
      if E /= None then
         Error := E;
         return;
      end if;
      for I in Id'Range loop
         Id (I) := C.C.Node (Id_Pos + I - 1);
      end loop;

      Read_Object (H, C.C, Id, Obj, OL, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.Links.Parse_Link_Body
        (Obj, 1, OL, C.C.S_Off, Name, Len, Target, E);
      Error := E;
   end Next_Link;

   --  ------------------------------------------------------------------
   --  Attribute stream
   --  ------------------------------------------------------------------

   procedure Open_Attributes
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      C          : out Attr_Cursor;
      Total      : out Unsigned_64;
      Error      : out Error_Kind)
   is
      E : Error_Kind;
   begin
      Load_Common (H, Heap_Addr, Btree_Addr, S_Off, S_Len,
                   C.C, Total, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if C.C.Tree.Btype /= Hdf5_Spot.V2_Btree.Type_Attr_Name then
         Error := Bad_Layout;
         return;
      end if;
      --  Dense attribute heap IDs are the 8-byte form.
      if C.C.Heap.Id_Len /= 8 or else C.C.Tree.Rec_Size /= 17 then
         Error := Unsupported;
         return;
      end if;
      Error := None;
   end Open_Attributes;

   procedure Next_Attribute
     (H    : Handle;
      C    : in out Attr_Cursor;
      Name : out String;
      Len  : out Natural;
      Error : out Error_Kind)
   is
      Obj   : Byte_Buffer (1 .. Buffer_Index (Max_Object_Prefix)) :=
        [others => 0];
      Id    : Byte_Buffer (1 .. 8) := [others => 0];
      Rec   : Buffer_Index;
      Hash  : Unsigned_32;
      Id_Pos : Buffer_Index;
      OL    : Natural;
      Tmp   : Hdf5_Spot.Attributes.Attr_Name;
      E     : Error_Kind;
   begin
      Len := 0;
      for I in Name'Range loop
         Name (I) := ' ';
      end loop;
      Error := Bad_Layout;

      Next_Record (H, C.C, Rec, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.V2_Btree.Attr_Name_Record
        (C.C.Node, Rec, C.C.Tree, Hash, Id_Pos, E);
      if E /= None then
         Error := E;
         return;
      end if;
      for I in Id'Range loop
         Id (I) := C.C.Node (Id_Pos + I - 1);
      end loop;
      Read_Object (H, C.C, Id, Obj, OL, E);
      if E /= None then
         Error := E;
         return;
      end if;
      Hdf5_Spot.Attributes.Attr_Name_At
        (Obj, 1, OL, Tmp, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Tmp.Len > Name'Length then
         Error := No_Space;
         return;
      end if;
      for I in 1 .. Tmp.Len loop
         Name (Name'First + I - 1) :=
           Character'Val (Tmp.Text (I));
      end loop;
      Len := Tmp.Len;
      Error := None;
   end Next_Attribute;

   --  ------------------------------------------------------------------
   --  Hash-directed lookup
   --  ------------------------------------------------------------------

   type Object_Kind is (Link_Object, Attr_Object);

   function Same_Name
     (Buf  : Byte_Buffer;
      Len  : Natural;
      Name : String) return Boolean
   is
   begin
      if Len /= Name'Length then
         return False;
      end if;
      for I in 1 .. Len loop
         if Character'Val (Buf (Buffer_Index (I)))
           /= Name (Name'First + I - 1)
         then
            return False;
         end if;
      end loop;
      return True;
   end Same_Name;

   function Rec_Hash
     (C      : Common;
      Rec    : Buffer_Index;
      Kind   : Object_Kind;
      Error  : out Error_Kind) return Unsigned_32
   is
      H   : Unsigned_32;
      Id  : Buffer_Index;
      E   : Error_Kind;
   begin
      if Kind = Link_Object then
         Hdf5_Spot.V2_Btree.Link_Name_Record
           (C.Node, Rec, C.Tree, C.Heap.Id_Len, H, Id, E);
      else
         Hdf5_Spot.V2_Btree.Attr_Name_Record
           (C.Node, Rec, C.Tree, H, Id, E);
      end if;
      Error := E;
      return H;
   end Rec_Hash;

   procedure Find_Object
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      Name       : String;
      Kind       : Object_Kind;
      Obj        : out Byte_Buffer;
      Obj_Len    : out Natural;
      Found      : out Boolean;
      Target     : out File_Offset;
      Error      : out Error_Kind)
   is
      C     : Common;
      Total : Unsigned_64;
      E     : Error_Kind;
      NBuf  : Byte_Buffer (1 .. 256) := [others => 0];
      Hash  : Unsigned_32;
      A     : File_Offset;
      NR    : Natural;
      Lv    : Natural;
      Idx   : Natural;
      Rec   : Buffer_Index;
      Id    : Byte_Buffer (1 .. 64) := [others => 0];
      Id_Pos : Buffer_Index;
      RH    : Unsigned_32;
      Need_Scan : Boolean := False;
      OL    : Natural;
      Tmp   : Hdf5_Spot.Attributes.Attr_Name;
      Tgt   : File_Offset;
      Nm    : String (1 .. Hdf5_Spot.Links.Max_Link_Name);
      NL    : Natural;
      CA    : File_Offset;
      CN    : Natural;
      CT    : Unsigned_64;
   begin
      Obj_Len := 0;
      Found := False;
      Target := 0;
      for I in Obj'Range loop
         Obj (I) := 0;
      end loop;
      Error := Bad_Layout;

      if Name'Length = 0 or else Name'Length > NBuf'Length then
         Error := Unsupported;
         return;
      end if;
      for I in Name'Range loop
         NBuf (Buffer_Index (I - Name'First + 1)) :=
           Character'Pos (Name (I));
      end loop;
      Hash := Hdf5_Spot.Jenkins_Lookup3
        (NBuf (1 .. Buffer_Index (Name'Length)));

      Load_Common (H, Heap_Addr, Btree_Addr, S_Off, S_Len, C, Total, E);
      if E /= None then
         Error := E;
         return;
      end if;
      if Kind = Link_Object then
         if C.Tree.Btype /= Hdf5_Spot.V2_Btree.Type_Link_Name
           or else C.Tree.Rec_Size /= 4 + C.Heap.Id_Len
         then
            Error := Bad_Layout;
            return;
         end if;
      else
         if C.Tree.Btype /= Hdf5_Spot.V2_Btree.Type_Attr_Name
           or else C.Tree.Rec_Size /= 17
           or else C.Heap.Id_Len /= 8
         then
            Error := Unsupported;
            return;
         end if;
      end if;
      if C.Tree.Total = 0 then
         Error := None;
         return;
      end if;

      A := C.Tree.Root;
      NR := C.Tree.Root_NRec;
      Lv := C.Tree.Depth;
      loop
         Load_Node (H, C, A, Lv, NR, E);
         if E /= None then
            Error := E;
            return;
         end if;

         --  Check every record at this node with the target hash.
         for I in 0 .. NR - 1 loop
            Hdf5_Spot.V2_Btree.Record_Pos
              (1, C.Tree, I, Rec, E);
            if E /= None then
               Error := E;
               return;
            end if;
            RH := Rec_Hash (C, Rec, Kind, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if RH = Hash then
               Need_Scan := True;
               if Kind = Link_Object then
                  Hdf5_Spot.V2_Btree.Link_Name_Record
                    (C.Node, Rec, C.Tree, C.Heap.Id_Len, RH, Id_Pos, E);
               else
                  Hdf5_Spot.V2_Btree.Attr_Name_Record
                    (C.Node, Rec, C.Tree, RH, Id_Pos, E);
               end if;
               if E /= None then
                  Error := E;
                  return;
               end if;
               for K in 1 .. C.Heap.Id_Len loop
                  Id (K) := C.Node
                    (Id_Pos + Buffer_Index (K) - 1);
               end loop;
               Read_Object (H, C, Id (1 .. C.Heap.Id_Len), Obj, OL, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if Kind = Link_Object then
                  Hdf5_Spot.Links.Parse_Link_Body
                    (Obj, 1, OL, S_Off, Nm, NL, Tgt, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  if NL = Name'Length
                    and then Nm (1 .. NL) = Name
                  then
                     Found := True;
                     Target := Tgt;
                     Obj_Len := OL;
                     Error := None;
                     return;
                  end if;
               else
                  Hdf5_Spot.Attributes.Attr_Name_At
                    (Obj, 1, OL, Tmp, E);
                  if E /= None then
                     Error := E;
                     return;
                  end if;
                  if Tmp.Len = Name'Length
                    and then Same_Name
                      (Tmp.Text, Tmp.Len, Name)
                  then
                     Found := True;
                     Obj_Len := OL;
                     Error := None;
                     return;
                  end if;
               end if;
            end if;
         end loop;

         exit when Lv = 0;

         --  Descend into the child that covers the target hash.
         Idx := 0;
         while Idx < NR loop
            Hdf5_Spot.V2_Btree.Record_Pos
              (1, C.Tree, Idx, Rec, E);
            if E /= None then
               Error := E;
               return;
            end if;
            RH := Rec_Hash (C, Rec, Kind, E);
            if E /= None then
               Error := E;
               return;
            end if;
            exit when RH > Hash;
            Idx := Idx + 1;
         end loop;
         Hdf5_Spot.V2_Btree.Child_Ptr
           (C.Node, 1, C.Tree, C.Layout, Lv, NR, Idx, S_Off,
            CA, CN, CT, E);
         if E /= None then
            Error := E;
            return;
         end if;
         A := CA;
         NR := CN;
         Lv := Lv - 1;
      end loop;

      if not Need_Scan then
         Error := None;
         return;
      end if;

      --  A hash collision (or a duplicate hash whose first record had a
      --  different name): scan the whole tree for equal hashes. This is
      --  rare and never allocates.
      Load_Common (H, Heap_Addr, Btree_Addr, S_Off, S_Len, C, Total, E);
      if E /= None then
         Error := E;
         return;
      end if;
      loop
         Next_Record (H, C, Rec, E);
         if E = Not_Found then
            Error := None;
            return;
         elsif E /= None then
            Error := E;
            return;
         end if;
         RH := Rec_Hash (C, Rec, Kind, E);
         if E /= None then
            Error := E;
            return;
         end if;
         if RH = Hash then
            if Kind = Link_Object then
               Hdf5_Spot.V2_Btree.Link_Name_Record
                 (C.Node, Rec, C.Tree, C.Heap.Id_Len, RH, Id_Pos, E);
            else
               Hdf5_Spot.V2_Btree.Attr_Name_Record
                 (C.Node, Rec, C.Tree, RH, Id_Pos, E);
            end if;
            if E /= None then
               Error := E;
               return;
            end if;
            for K in Id'Range loop
               Id (K) := C.Node (Id_Pos + K - 1);
            end loop;
            Read_Object (H, C, Id (1 .. C.Heap.Id_Len), Obj, OL, E);
            if E /= None then
               Error := E;
               return;
            end if;
            if Kind = Link_Object then
               Hdf5_Spot.Links.Parse_Link_Body
                 (Obj, 1, OL, S_Off, Nm, NL, Tgt, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if NL = Name'Length and then Nm (1 .. NL) = Name then
                  Found := True;
                  Target := Tgt;
                  Obj_Len := OL;
                  Error := None;
                  return;
               end if;
            else
               Hdf5_Spot.Attributes.Attr_Name_At
                 (Obj, 1, OL, Tmp, E);
               if E /= None then
                  Error := E;
                  return;
               end if;
               if Tmp.Len = Name'Length
                 and then Same_Name (Tmp.Text, Tmp.Len, Name)
               then
                  Found := True;
                  Obj_Len := OL;
                  Error := None;
                  return;
               end if;
            end if;
         end if;
      end loop;
   end Find_Object;

   procedure Find_Link
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      Name       : String;
      Target     : out File_Offset;
      Error      : out Error_Kind)
   is
      Obj   : Byte_Buffer (1 .. Buffer_Index (Max_Object_Prefix)) :=
        [others => 0];
      OL    : Natural;
      Found : Boolean;
   begin
      Find_Object (H, Heap_Addr, Btree_Addr, S_Off, S_Len, Name,
                   Link_Object, Obj, OL, Found, Target, Error);
      if Error = None and then not Found then
         Error := Not_Found;
      end if;
   end Find_Link;

   procedure Find_Attribute
     (H          : Handle;
      Heap_Addr  : File_Offset;
      Btree_Addr : File_Offset;
      S_Off      : Natural;
      S_Len      : Natural;
      Name       : String;
      Obj        : out Byte_Buffer;
      Obj_Len    : out Natural;
      Found      : out Boolean;
      Error      : out Error_Kind)
   is
      Tgt : File_Offset;
   begin
      Find_Object (H, Heap_Addr, Btree_Addr, S_Off, S_Len, Name,
                   Attr_Object, Obj, Obj_Len, Found, Tgt, Error);
   exception
      when others =>
         Error := Io_Error;
   end Find_Attribute;


end Hdf5_Spot.Dense;
