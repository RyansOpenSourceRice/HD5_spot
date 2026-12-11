/*  Copyright 2026 Ryan
 *  SPDX-License-Identifier: Apache-2.0
 *
 *  Dense-storage C API check: a short buffer must report NO_SPACE
 *  with the exact total, and a large buffer must list every entry.
 *  Usage: e2e_c_dense names <file> <group-path> <expected-count>
 *         e2e_c_dense attrs <file> <object-path> <expected-count>
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "hdf5_spot.h"

extern void adainit(void);
extern void adafinal(void);

static int check(int h, const char *path, int expected, int attrs) {
  char small[16];
  char *big;
  int count = -1;
  int rc;
  size_t cap = (size_t)expected * 300 + 4096;

  big = malloc(cap);
  if (!big) {
    return 1;
  }

  if (attrs) {
    rc = hdf5_list_attrs(h, path, small, sizeof small, &count);
  } else {
    rc = hdf5_list_names(h, path, small, sizeof small, &count);
  }
  if (rc != HDF5_NO_SPACE || count != expected) {
    fprintf(stderr, "short %s: rc=%d count=%d want=%d (%s)\n",
            attrs ? "attrs" : "names", rc, count, expected, hdf5_last_error());
    free(big);
    return 1;
  }

  count = -1;
  if (attrs) {
    rc = hdf5_list_attrs(h, path, big, cap, &count);
  } else {
    rc = hdf5_list_names(h, path, big, cap, &count);
  }
  if (rc != HDF5_OK || count != expected) {
    fprintf(stderr, "full %s: rc=%d count=%d want=%d (%s)\n",
            attrs ? "attrs" : "names", rc, count, expected, hdf5_last_error());
    free(big);
    return 1;
  }

  /* Every segment must be NUL-terminated and non-empty. */
  {
    const char *p = big;
    int seen = 0;
    while (*p) {
      size_t n = strlen(p);
      if (n == 0) {
        fprintf(stderr, "empty segment\n");
        free(big);
        return 1;
      }
      seen++;
      p += n + 1;
    }
    if (seen != expected) {
      fprintf(stderr, "walked %d segments, want %d\n", seen, expected);
      free(big);
      return 1;
    }
  }

  free(big);
  return 0;
}

int main(int argc, char **argv) {
  int h = -1;
  int rc;

  if (argc != 5) {
    fprintf(stderr, "usage: %s <names|attrs> <file> <path> <count>\n", argv[0]);
    return 2;
  }
  adainit();
  rc = hdf5_open(argv[2], &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "open: %s\n", hdf5_last_error());
    adafinal();
    return 1;
  }
  rc = check(h, argv[3], atoi(argv[4]), strcmp(argv[1], "attrs") == 0);
  if (hdf5_close(h) != HDF5_OK) {
    rc = 1;
  }
  adafinal();
  return rc;
}
