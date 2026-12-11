--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for chunked reads: layout parse, B-tree node parse
--  (single, multi, filtered), filter pipeline parse and refusals.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Chunked_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Chunked_Layout (T : in out Case_T);
   procedure Test_Single_Chunk_Node (T : in out Case_T);
   procedure Test_Multi_Chunk_Layout (T : in out Case_T);
   procedure Test_Multi_Chunk_Node (T : in out Case_T);
   procedure Test_Partial_Edge_Accepted (T : in out Case_T);
   procedure Test_Filtered_Refused (T : in out Case_T);
   procedure Test_Filter_Deflate (T : in out Case_T);
   procedure Test_Filter_Shuffle_Deflate (T : in out Case_T);
   procedure Test_Filter_Bad_Order (T : in out Case_T);
   procedure Test_Filtered_Node (T : in out Case_T);
   procedure Test_Unshuffle (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Chunked_Cases;
