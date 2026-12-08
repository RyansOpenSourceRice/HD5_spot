--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for old-style group symbols: message walk, B-tree v1
--  node, SNOD node, heap header, and heap name extraction.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Symbol_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Symbol_Message (T : in out Case_T);
   procedure Test_Btree_Node (T : in out Case_T);
   procedure Test_Btree_Rejects (T : in out Case_T);
   procedure Test_Snod_Node (T : in out Case_T);
   procedure Test_Heap_Head (T : in out Case_T);
   procedure Test_Heap_Name (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Symbol_Cases;
