--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for v0.6.0 single-chunk reads: chunked layout parse,
--  B-tree node parse, multi-chunk and filtered refusals.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Chunked_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Chunked_Layout (T : in out Case_T);
   procedure Test_Single_Chunk_Node (T : in out Case_T);
   procedure Test_Multi_Chunk_Refused (T : in out Case_T);
   procedure Test_Filtered_Refused (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Chunked_Cases;
