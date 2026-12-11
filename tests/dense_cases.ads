--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0
--
--  AUnit suite for dense storage: version-2 B-tree header/layout/
--  node/child parsing, fractal heap header/ID/row mapping, direct
--  block checksums (the whole-block, zeroed-field variant libhdf5
--  uses), dense link/attribute info extraction, and link body parse.
--  All vectors are synthetic so the suite is hermetic; the E2E
--  oracle pins the same structures against h5py-produced files.

with AUnit.Assertions; use AUnit.Assertions;
with AUnit.Test_Fixtures;
with AUnit.Test_Suites; use AUnit.Test_Suites;
with Interfaces; use Interfaces;
with Hdf5_Spot; use Hdf5_Spot;
with Hdf5_Spot.V2_Btree;
with Hdf5_Spot.Fractal_Heap;
with Hdf5_Spot.Links;
with Hdf5_Spot.Attributes;

package Dense_Cases is

   type Case_T is new AUnit.Test_Fixtures.Test_Fixture with null record;

   procedure Test_Btree_Layout (T : in out Case_T);
   procedure Test_Btree_Child_Ptr (T : in out Case_T);
   procedure Test_Heap_Header (T : in out Case_T);
   procedure Test_Heap_Ids (T : in out Case_T);
   procedure Test_Heap_Row_Map (T : in out Case_T);
   procedure Test_Direct_Checksum (T : in out Case_T);
   procedure Test_Dense_Info (T : in out Case_T);
   procedure Test_Link_Body (T : in out Case_T);

   function Suite return Access_Test_Suite;

private

   procedure Put_Bthd
     (Buf : in out Byte_Buffer; Depth : Natural; NRec : Natural);
   procedure Put_Frhp
     (Buf : in out Byte_Buffer; Id_Len : Natural);

end Dense_Cases;
