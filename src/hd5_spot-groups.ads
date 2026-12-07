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

with Hd5_Spot.Stream_File;
with Hd5_Spot.Symbol; use Hd5_Spot.Symbol;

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

end Hd5_Spot.Groups;
