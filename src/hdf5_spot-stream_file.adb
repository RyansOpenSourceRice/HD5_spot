--  Copyright 2026 Ryan
--  SPDX-License-Identifier: Apache-2.0

pragma SPARK_Mode (Off);

with Ada.Streams.Stream_IO;

package body Hdf5_Spot.Stream_File is

   use Ada.Streams.Stream_IO;

   type Slot is record
      Open : Boolean := False;
      File : File_Type;
   end record;

   Table : array (Handle) of Slot;

   procedure Open_Read
     (Path   : String;
      H      : out Handle;
      Error  : out Error_Kind)
   is
      Free : Natural := 0;
   begin
      H := Handle'First;
      Error := Too_Many_Open;
      for I in Handle loop
         if not Table (I).Open then
            Free := I;
            exit;
         end if;
      end loop;
      if Free = 0 then
         return;
      end if;
      H := Free;
      begin
         Open (Table (H).File, In_File, Path);
         Table (H).Open := Is_Open (Table (H).File);
         Error := (if Table (H).Open then None else Io_Error);
      exception
         when others =>
            Table (H).Open := False;
            Error := Io_Error;
      end;
   end Open_Read;

   procedure Close (H : Handle) is
   begin
      if Table (H).Open then
         begin
            Close (Table (H).File);
         exception
            when others =>
               null;
         end;
         Table (H).Open := False;
      end if;
   end Close;

   procedure Create_Write
     (Path   : String;
      H      : out Handle;
      Error  : out Error_Kind)
   is
      Free : Natural := 0;
   begin
      H := Handle'First;
      Error := Too_Many_Open;
      for I in Handle loop
         if not Table (I).Open then
            Free := I;
            exit;
         end if;
      end loop;
      if Free = 0 then
         return;
      end if;
      H := Free;
      begin
         Create (Table (H).File, Out_File, Path);
         Table (H).Open := Is_Open (Table (H).File);
         Error := (if Table (H).Open then None else Io_Error);
      exception
         when others =>
            Table (H).Open := False;
            Error := Io_Error;
      end;
   end Create_Write;

   procedure Write_At
     (H      : Handle;
      Offset : File_Offset;
      Buf    : Byte_Buffer;
      Error  : out Error_Kind)
   is
      use Ada.Streams;
      Item : Stream_Element_Array (1 .. Stream_Element_Offset (Buf'Length));
   begin
      Error := Io_Error;
      if Buf'Length = 0 then
         Error := Bad_Offset;
         return;
      end if;
      if not Table (H).Open then
         Error := Not_Open;
         return;
      end if;
      if Offset >= File_Offset (Positive_Count'Last) then
         Error := Bad_Offset;
         return;
      end if;
      for I in Buf'Range loop
         Item (Item'First + Stream_Element_Offset (I - Buf'First)) :=
           Stream_Element (Buf (I));
      end loop;
      begin
         Set_Index (Table (H).File, Positive_Count (Offset + 1));
         Write (Table (H).File, Item);
         Error := None;
      exception
         when others =>
            Error := Io_Error;
      end;
   end Write_At;

   function Is_Open (H : Handle) return Boolean is
     (Table (H).Open);

   procedure Read_At
     (H      : Handle;
      Offset : File_Offset;
      Buf    : out Byte_Buffer;
      Error  : out Error_Kind)
   is
      use Ada.Streams;
      Item : Stream_Element_Array (1 .. Stream_Element_Offset (Buf'Length));
      Last : Stream_Element_Offset;
   begin
      Error := Io_Error;
      Buf := [others => 0];
      if not Table (H).Open then
         Error := Not_Open;
         return;
      end if;
      --  Stream_IO indices are 1-based: file byte N lives at index N + 1.
      --  Add one in 64 bits first: converting a zero offset directly
      --  to Positive_Count would raise.
      if Offset >= File_Offset (Positive_Count'Last) then
         Error := Bad_Offset;
         return;
      end if;
      begin
         Set_Index (Table (H).File, Positive_Count (Offset + 1));
         Read (Table (H).File, Item, Last);
         if Last /= Item'Last then
            return;
         end if;
         for I in Buf'Range loop
            Buf (I) := Unsigned_8 (Item (Item'First +
              Stream_Element_Offset (I - Buf'First)));
         end loop;
         Error := None;
      exception
         when others =>
            Error := Io_Error;
      end;
   end Read_At;

   procedure File_Size
     (H     : Handle;
      Bytes : out File_Offset;
      Error : out Error_Kind)
   is
   begin
      Bytes := 0;
      Error := Io_Error;
      if not Table (H).Open then
         Error := Not_Open;
         return;
      end if;
      begin
         Bytes := File_Offset (Size (Table (H).File));
         Error := None;
      exception
         when others =>
            Error := Io_Error;
      end;
   end File_Size;

end Hdf5_Spot.Stream_File;
