--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for the v0.13.0 chunk index layers: v1 B-tree node
--  decode, paged Fixed Array prefix/bitmap/entry, Extensible Array
--  header/geometry/locate, v2 B-tree chunk records, and the
--  implicit-index cursor.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Chunk_Index_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_V1_Multi_Level (T : in out Case_T);
   procedure Test_Fixed_Array_Paged (T : in out Case_T);
   procedure Test_Extensible_Header (T : in out Case_T);
   procedure Test_Extensible_Block_Offset (T : in out Case_T);
   procedure Test_Bt2_Chunk_Record (T : in out Case_T);
   procedure Test_Implicit_Cursor (T : in out Case_T);
   procedure Test_Partial_Edge_Bytes (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Chunk_Index_Cases;
