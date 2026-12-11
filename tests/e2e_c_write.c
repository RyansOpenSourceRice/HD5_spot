/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C write test: create a file with one contiguous int32 dataset
 * through the public ABI, then read it straight back through the
 * same ABI. Byte comparison against h5dump happens in e2e_oracle.sh;
 * here only the round trip through hdf5_* must hold.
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
  unsigned long long dims[2] = {4, 6};
  unsigned char data[96];
  unsigned char back[96];
  unsigned long long size = 0;
  int i;

  if (argc != 2) {
    fprintf(stderr, "usage: e2e_c_write <out.h5>\n");
    return 2;
  }
  for (i = 0; i < 24; i++) {
    data[4 * i] = (unsigned char)(i + 1);
    data[4 * i + 1] = 0;
    data[4 * i + 2] = 0;
    data[4 * i + 3] = 0;
  }
  adainit();
  rc = hdf5_write_dataset_file(argv[1], "wdata", 2, dims, 0, 4,
                              data, sizeof data);
  if (rc != HDF5_OK) {
    fprintf(stderr, "write: %s\n", hdf5_last_error());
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
  if (rc != HDF5_OK || count != 1 || strcmp(buf, "wdata") != 0) {
    fprintf(stderr, "list: %s (count=%d)\n", hdf5_last_error(), count);
    adafinal();
    return 1;
  }
  rc = hdf5_attr_size(h, "/", "nope", &size);
  if (rc != HDF5_NOT_FOUND) {
    fprintf(stderr, "fresh file has no attrs: rc=%d\n", rc);
    adafinal();
    return 1;
  }
  /* Data address for this exact layout (sb 48 + root hdr 40 +
   * b-tree 544 + snod 328 + heap 32 + heap seg 32 + dset hdr 104):
   * pinning it checks the planner, not just the bytes. */
  rc = hdf5_read_at(h, 1128, back, sizeof back);
  if (rc != HDF5_OK || memcmp(back, data, sizeof data) != 0) {
    fprintf(stderr, "read back: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  printf("C write OK (wdata 4x6 int32 round trip)\n");
  adafinal();
  return 0;
}
