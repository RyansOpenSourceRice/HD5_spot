--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for the superblock parser: synthetic v0/v2 heads parse,
--  bad signature, bad version, and bad sizes are rejected.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package Superblock_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_V2_Parses (T : in out Case_T);
   procedure Test_V0_Parses (T : in out Case_T);
   procedure Test_Bad_Signature (T : in out Case_T);
   procedure Test_Bad_Version (T : in out Case_T);
   procedure Test_Bad_Sizes (T : in out Case_T);

   function Suite return Access_Test_Suite;

end Superblock_Cases;
