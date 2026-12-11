/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C smoke test: open the E2E fixture, list the root group, read the
 * superblock. Exit nonzero on any mismatch.
 *
 * NOTE (static linking): the Ada runtime needs elaboration. When this
 * file is built through the c_smoke GPR project, gprbind generates
 * adainit/adafinal and links them in; call them as below. The same
 * two calls are required by any C program statically linking the
 * library (see README).
 */

#include <stdio.h>
#include <string.h>
#include "hdf5_spot.h"

extern void adainit(void);
extern void adafinal(void);

int run(const char *path);
int run_attrs(const char *path);

int main(int argc, char **argv) {
  int rc;

  if (argc != 2 && argc != 3) {
    fprintf(stderr, "usage: e2e_c_smoke <fixture.h5> [attr.h5]\n");
    return 2;
  }
  adainit();
  rc = run(argv[1]);
  if (rc == 0 && argc == 3) {
    rc = run_attrs(argv[2]);
  }
  adafinal();
  return rc;
}

int run(const char *path) {
  int h = -1;
  int rc;
  int count = 0;
  char buf[1024];
  unsigned char version = 0;
  unsigned long long eof_at = 0, root_at = 0;

  rc = hdf5_open(path, &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "open: %s\n", hdf5_last_error());
    return 1;
  }
  rc = hdf5_superblock(h, &version, &eof_at, &root_at);
  if (rc != HDF5_OK || (version != 0 && version != 2 && version != 3)) {
    fprintf(stderr, "superblock: %s\n", hdf5_last_error());
    return 1;
  }
  rc = hdf5_list_names(h, "/", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 4) {
    fprintf(stderr, "list: %s (count=%d)\n", hdf5_last_error(), count);
    return 1;
  }
  {
    /* NUL-separated segments: strstr cannot see past the first NUL,
     * so walk them with strcmp. */
    const char *p = buf;
    int found_i32 = 0, found_grp = 0;
    for (int i = 0; i < count; i++) {
      if (strcmp(p, "dset_i32") == 0) {
        found_i32 = 1;
      }
      if (strcmp(p, "grp") == 0) {
        found_grp = 1;
      }
      p += strlen(p) + 1;
    }
    if (!found_i32 || !found_grp) {
      fprintf(stderr, "list content wrong\n");
      return 1;
    }
  }
  /* Missing group resolves to NOT_FOUND, never a crash. */
  rc = hdf5_list_names(h, "/nope", buf, sizeof buf, &count);
  if (rc != HDF5_NOT_FOUND) {
    fprintf(stderr, "missing group: rc=%d\n", rc);
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "close: %s\n", hdf5_last_error());
    return 1;
  }
  printf("C smoke OK (superblock v%u, root has %d links)\n", version, 4);
  return 0;
}

int run_attrs(const char *path) {
  int h = -1;
  int rc;
  int count = 0;
  char buf[1024];
  unsigned long long size = 0;
  unsigned char val[8];

  rc = hdf5_open(path, &h);
  if (rc != HDF5_OK || h <= 0) {
    fprintf(stderr, "attr open: %s\n", hdf5_last_error());
    return 1;
  }
  rc = hdf5_list_attrs(h, "/", buf, sizeof buf, &count);
  if (rc != HDF5_OK || count != 2) {
    fprintf(stderr, "attr list: %s (count=%d)\n", hdf5_last_error(), count);
    return 1;
  }
  {
    const char *p = buf;
    int found_int = 0, found_flt = 0;
    for (int i = 0; i < count; i++) {
      if (strcmp(p, "root_int") == 0) {
        found_int = 1;
      }
      if (strcmp(p, "root_flt") == 0) {
        found_flt = 1;
      }
      p += strlen(p) + 1;
    }
    if (!found_int || !found_flt) {
      fprintf(stderr, "attr list content wrong\n");
      return 1;
    }
  }
  rc = hdf5_attr_size(h, "/", "root_int", &size);
  if (rc != HDF5_OK || size != 8) {
    fprintf(stderr, "attr size: %s (size=%llu)\n", hdf5_last_error(), size);
    return 1;
  }
  rc = hdf5_read_attr(h, "/", "root_int", val, sizeof val);
  if (rc != HDF5_OK || val[0] != 42) {
    fprintf(stderr, "attr read: %s\n", hdf5_last_error());
    return 1;
  }
  /* Present-but-unreadable data refuses honestly. */
  rc = hdf5_read_attr(h, "/dset", "units", val, sizeof val);
  if (rc != HDF5_UNSUPPORTED) {
    fprintf(stderr, "string attr: rc=%d\n", rc);
    return 1;
  }
  /* Missing names are NOT_FOUND, never a crash. */
  rc = hdf5_attr_size(h, "/dset", "nosuch", &size);
  if (rc != HDF5_NOT_FOUND) {
    fprintf(stderr, "missing attr: rc=%d\n", rc);
    return 1;
  }
  rc = hdf5_close(h);
  if (rc != HDF5_OK) {
    fprintf(stderr, "attr close: %s\n", hdf5_last_error());
    return 1;
  }
  printf("C smoke attrs OK (2 root attrs, root_int=42)\n");
  return 0;
}
