--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for streaming: object-header walk, read plan, Stream_File
--  round-trip (including the offset-0 regression), writer stubs, and
--  the C API open/read/close path.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Streaming_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Locate (T : in out Case_T);
   procedure Test_Chunked_Unsupported (T : in out Case_T);
   procedure Test_Read_Plan (T : in out Case_T);
   procedure Test_Stream_File (T : in out Case_T);
   procedure Test_Writer_Guards (T : in out Case_T);
   procedure Test_C_API (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Streaming_Cases;
