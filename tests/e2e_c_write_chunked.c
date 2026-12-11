/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C chunked write test: create the same mixed file as
 * examples/write_chunked through hdf5_write_multi_file
 * (H5Fcreate/H5Gcreate/H5Dcreate/H5Dwrite equivalent, single-shot),
 * including the chunking property, then verify the datasets through
 * the same ABI. Byte comparison against the Ada producer happens in
 * tests/compat.sh.
 *
 * NOTE (static linking): see e2e_c_smoke.c for the adainit note.
 */

#include <stdio.h>
#include <string.h>
#include "hdf5_spot.h"

extern void adainit(void);
extern void adafinal(void);

static void put_i32(unsigned char *b, unsigned long long v) {
  int k;
  for (k = 0; k < 4; k++)
    b[k] = (unsigned char)((v >> (8 * k)) & 0xFFu);
}

int main(int argc, char **argv) {
  int h = -1;
  int rc;
  int count = 0;
  char buf[256];
  unsigned char d1[96];
  unsigned char d2[256];
  unsigned char d3[48];
  unsigned long long dims1[8] = {4, 6, 0, 0, 0, 0, 0, 0};
  unsigned long long dims2[8] = {8, 8, 0, 0, 0, 0, 0, 0};
  unsigned long long dims3[8] = {12, 0, 0, 0, 0, 0, 0, 0};
  unsigned long long ck2[8] = {4, 4, 0, 0, 0, 0, 0, 0};
  unsigned long long ck3[8] = {3, 0, 0, 0, 0, 0, 0, 0};
  const char *groups[1] = {"grp"};
  struct hdf5_dataset_spec ds[3];
  int i;

  if (argc != 2) {
    fprintf(stderr, "usage: e2e_c_write_chunked <out.h5>\n");
    return 2;
  }
  for (i = 1; i <= 24; i++)
    put_i32(&d1[(i - 1) * 4], (unsigned long long)i);
  for (i = 1; i <= 64; i++)
    put_i32(&d2[(i - 1) * 4], (unsigned long long)i);
  for (i = 1; i <= 12; i++)
    put_i32(&d3[(i - 1) * 4], (unsigned long long)(99 + i));

  memset(ds, 0, sizeof ds);
  ds[0].path = "dset_i32";
  ds[0].rank = 2;
  memcpy(ds[0].dims, dims1, sizeof dims1);
  ds[0].dtype_class = 0;
  ds[0].dtype_size = 4;
  ds[0].data = d1;
  ds[0].len = sizeof d1;

  ds[1].path = "grp/cdata";
  ds[1].rank = 2;
  memcpy(ds[1].dims, dims2, sizeof dims2);
  ds[1].dtype_class = 0;
  ds[1].dtype_size = 4;
  ds[1].data = d2;
  ds[1].len = sizeof d2;
  ds[1].chunk_rank = 2;
  memcpy(ds[1].chunk_dims, ck2, sizeof ck2);

  ds[2].path = "grp/r1";
  ds[2].rank = 1;
  memcpy(ds[2].dims, dims3, sizeof dims3);
  ds[2].dtype_class = 0;
  ds[2].dtype_size = 4;
  ds[2].data = d3;
  ds[2].len = sizeof d3;
  ds[2].chunk_rank = 1;
  memcpy(ds[2].chunk_dims, ck3, sizeof ck3);

  adainit();
  rc = hdf5_write_multi_file(argv[1], groups, 1, ds, 3);
  if (rc != HDF5_OK) {
    fprintf(stderr, "write_multi_file: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_open(argv[1], &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "open: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_list_names(h, "/", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 2) {
    fprintf(stderr, "root list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_list_names(h, "/grp", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 2) {
    fprintf(stderr, "grp list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  printf("C chunked write OK (contiguous + rank-1/rank-2 chunks)\n");
  adafinal();
  return 0;
}
