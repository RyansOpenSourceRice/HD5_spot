--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for modern-format reads: Jenkins lookup3 tail case,
--  OHDR prefix variants, packed message headers with creation order,
--  chunk checksums, compact link messages (and dense/soft refusals),
--  dataspace v2, layout v5 single chunk, filter pipeline v2, the
--  Fixed Array index (v4 and v5 entry forms), and attribute v3 with
--  a version-2 scalar dataspace.

with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;

package V2_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Jenkins_Twelve (T : in out Case_T);
   procedure Test_Prefix_Flags (T : in out Case_T);
   procedure Test_Message_Creation_Order (T : in out Case_T);
   procedure Test_Checksum (T : in out Case_T);
   procedure Test_Compact_Links (T : in out Case_T);
   procedure Test_Dense_Links_Refused (T : in out Case_T);
   procedure Test_Soft_Link_Refused (T : in out Case_T);
   procedure Test_Layout_V5_Single (T : in out Case_T);
   procedure Test_Fixed_Array_V5 (T : in out Case_T);
   procedure Test_Fixed_Array_V4_Filtered (T : in out Case_T);
   procedure Test_Attribute_V3_Scalar (T : in out Case_T);

   function Suite return Access_Test_Suite;

end V2_Cases;
