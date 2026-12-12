/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C listing test for old-style groups above the 256-link cap:
 * exact count, first/last name, and HDF5_NO_SPACE with the exact
 * count when the caller buffer is short.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "hdf5_spot.h"

extern void adainit(void);
extern void adafinal(void);

static char big[1 << 20];

int main(int argc, char **argv) {
  int h = -1;
  int rc;
  int count = 0;
  int expected;
  char small[64];
  const char *p;

  if (argc != 6) {
    fprintf(stderr,
            "usage: e2e_c_list <file> <group> <count> <first> <last>\n");
    return 2;
  }
  expected = atoi(argv[3]);

  adainit();
  rc = hdf5_open(argv[1], &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "open: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = hdf5_list_names(h, argv[2], big, sizeof big, &count);
  if (rc != HDF5_OK || count != expected) {
    fprintf(stderr, "list: rc=%d count=%d want=%d %s\n",
            rc, count, expected, hdf5_last_error());
    adafinal();
    return 1;
  }
  if (strcmp(big, argv[4]) != 0) {
    fprintf(stderr, "first name: %s want %s\n", big, argv[4]);
    adafinal();
    return 1;
  }
  p = big;
  for (int i = 0; i < count - 1; i++) {
    p += strlen(p) + 1;
  }
  if (strcmp(p, argv[5]) != 0) {
    fprintf(stderr, "last name: %s want %s\n", p, argv[5]);
    adafinal();
    return 1;
  }

  count = -1;
  rc = hdf5_list_names(h, argv[2], small, sizeof small, &count);
  if (rc != HDF5_NO_SPACE || count != expected) {
    fprintf(stderr, "short list: rc=%d count=%d want=%d\n",
            rc, count, expected);
    adafinal();
    return 1;
  }

  rc = hdf5_close(h);
  adafinal();
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    return 1;
  }
  printf("C list OK (%d names, first=%s last=%s, short=%d)\n",
         expected, argv[4], argv[5], HDF5_NO_SPACE);
  return 0;
}
