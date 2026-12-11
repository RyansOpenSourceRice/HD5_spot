/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C attribute write test: create the same file as examples/write_attrs
 * through hdf5_write_multi_file_attrs (H5Fcreate/H5Gcreate/H5Dcreate
 * plus H5Acreate/H5Awrite equivalent, single-shot), then verify the
 * attributes through the same ABI. Byte comparison against the Ada
 * producer happens in tests/compat.sh.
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
  unsigned long long dims[8] = {4, 0, 0, 0, 0, 0, 0, 0};
  unsigned char values[16];
  unsigned int ver = 7;
  unsigned short level = 3;
  double scale = 1.5;
  const char *groups[1] = {"grp"};
  struct hdf5_dataset_spec ds[1];
  memset(ds, 0, sizeof ds);
  struct hdf5_attr_spec at[3];
  int i;

  if (argc != 2) {
    fprintf(stderr, "usage: e2e_c_write_attrs <out.h5>\n");
    return 2;
  }
  for (i = 0; i < 4; i++) {
    values[4 * i] = (unsigned char)(10 + i);
    values[4 * i + 1] = 0;
    values[4 * i + 2] = 0;
    values[4 * i + 3] = 0;
  }
  ds[0].path = "grp/dset";
  ds[0].rank = 1;
  memcpy(ds[0].dims, dims, sizeof dims);
  ds[0].dtype_class = 0;
  ds[0].dtype_size = 4;
  ds[0].data = values;
  ds[0].len = sizeof values;

  at[0].target = "";
  at[0].name = "version";
  at[0].dtype_class = 0;
  at[0].dtype_size = 4;
  at[0].value = &ver;
  at[1].target = "grp";
  at[1].name = "level";
  at[1].dtype_class = 0;
  at[1].dtype_size = 2;
  at[1].value = &level;
  at[2].target = "grp/dset";
  at[2].name = "scale";
  at[2].dtype_class = 1;
  at[2].dtype_size = 8;
  at[2].value = &scale;

  adainit();
  rc = hdf5_write_multi_file_attrs(argv[1], groups, 1, ds, 1, at, 3);
  if (rc != HDF5_OK) {
    fprintf(stderr, "write_multi_file_attrs: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_open(argv[1], &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "open: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_list_attrs(h, "/", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 1 || strcmp(buf, "version") != 0) {
    fprintf(stderr, "root attrs: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_list_attrs(h, "grp", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 1 || strcmp(buf, "level") != 0) {
    fprintf(stderr, "grp attrs: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_list_attrs(h, "grp/dset", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 1 || strcmp(buf, "scale") != 0) {
    fprintf(stderr, "dset attrs: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  printf("C attr write OK (root/group/dataset round trip)\n");
  adafinal();
  return 0;
}
