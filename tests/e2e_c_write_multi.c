/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C multi write test: create a nested multi-dataset file through
 * hdf5_write_multi_file (H5Fcreate/H5Gcreate/H5Dcreate norm,
 * single-shot), then list every group through the same ABI.
 * Byte comparison against h5dump/h5py happens in e2e_oracle.sh and
 * tests/compat.sh; here only structure through hdf5_* must hold.
 *
 * NOTE (static linking): see e2e_c_smoke.c for the adainit note.
 */

#include <stdio.h>
#include <string.h>
#include "hdf5_spot.h"

extern void adainit(void);
extern void adafinal(void);

int main(int argc, char **argv) {
  int h = -1;
  int rc;
  int count = 0;
  char buf[1024];
  unsigned long long d44[2] = {4, 6};
  unsigned long long d8[8] = {8, 0, 0, 0, 0, 0, 0, 0};
  unsigned char d1[96];
  unsigned char d2[96];
  unsigned char d3[64];
  int i;
  const char *groups[2] = {"grp", "grp/sub"};
  struct hdf5_dataset_spec ds[3];
  memset(ds, 0, sizeof ds);

  if (argc != 2) {
    fprintf(stderr, "usage: e2e_c_write_multi <out.h5>\n");
    return 2;
  }
  for (i = 0; i < 24; i++) {
    d1[4 * i] = (unsigned char)(i + 1);
    d1[4 * i + 1] = 0;
    d1[4 * i + 2] = 0;
    d1[4 * i + 3] = 0;
    d2[4 * i] = (unsigned char)(i + 25);
    d2[4 * i + 1] = 0;
    d2[4 * i + 2] = 0;
    d2[4 * i + 3] = 0;
  }
  /* fdata 0.5..4.0 as IEEE754 LE (same bit patterns as write_multi). */
  {
    unsigned long long bits[8] = {
      0x3FE0000000000000ULL, 0x3FF0000000000000ULL,
      0x3FF8000000000000ULL, 0x4000000000000000ULL,
      0x4004000000000000ULL, 0x4008000000000000ULL,
      0x400C000000000000ULL, 0x4010000000000000ULL
    };
    for (i = 0; i < 8; i++)
      memcpy(d3 + 8 * i, &bits[i], 8);
  }
  ds[0].path = "dset_i32";
  ds[0].rank = 2;
  memcpy(ds[0].dims, d44, sizeof d44);
  memset(ds[0].dims + 2, 0, 6 * sizeof ds[0].dims[0]);
  ds[0].dtype_class = 0;
  ds[0].dtype_size = 4;
  ds[0].data = d1;
  ds[0].len = sizeof d1;
  ds[1].path = "grp/gdata";
  ds[1].rank = 2;
  memcpy(ds[1].dims, d44, sizeof d44);
  memset(ds[1].dims + 2, 0, 6 * sizeof ds[1].dims[0]);
  ds[1].dtype_class = 0;
  ds[1].dtype_size = 4;
  ds[1].data = d2;
  ds[1].len = sizeof d2;
  ds[2].path = "grp/sub/fdata";
  ds[2].rank = 1;
  memcpy(ds[2].dims, d8, sizeof d8);
  ds[2].dtype_class = 1;
  ds[2].dtype_size = 8;
  ds[2].data = d3;
  ds[2].len = sizeof d3;

  adainit();
  rc = hdf5_write_multi_file(argv[1], groups, 2, ds, 3);
  if (rc != HDF5_OK) {
    fprintf(stderr, "write_multi: %s\n", hdf5_last_error());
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
  if (rc != HDF5_OK || count != 2 || strcmp(buf, "dset_i32") != 0) {
    fprintf(stderr, "root list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_list_names(h, "/grp", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 2 || strcmp(buf, "gdata") != 0) {
    fprintf(stderr, "grp list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_list_names(h, "/grp/sub", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 1 || strcmp(buf, "fdata") != 0) {
    fprintf(stderr, "sub list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  printf("C multi write OK (nested 3-dataset round trip)\n");
  adafinal();
  return 0;
}
