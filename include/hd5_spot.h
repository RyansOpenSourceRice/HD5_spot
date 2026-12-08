/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * C API for the Hd5_Spot pure-Ada HDF5 reader (subset, read-only,
 * streaming-first). Opaque integer handles; every function returns an int status and never raises into the caller. The static
 * buffer behind hd5_last_error is valid until the next hd5_* call.
 */

#ifndef HD5_SPOT_H
#define HD5_SPOT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HD5_OK          0
#define HD5_TRUNCATED   1
#define HD5_BAD_SIG     2
#define HD5_BAD_VERSION 3
#define HD5_BAD_OFFSET  4
#define HD5_BAD_SUM     5
#define HD5_BAD_LAYOUT  6
#define HD5_UNSUPPORTED 7
#define HD5_NO_SPACE    8
#define HD5_IO_ERROR    9
#define HD5_NOT_OPEN    10
#define HD5_BAD_HANDLE  11
#define HD5_TOO_MANY    12
#define HD5_NOT_FOUND   13

/* Open a file for streaming reads. On success *handle holds a
 * handle for the other calls. Path is NUL-terminated UTF-8. */
int hd5_open(const char *path, int *handle);

int hd5_close(int handle);

/* Read len bytes at absolute offset into buf. Short reads and zero
 * lengths are errors; size reads from parsed metadata. */
int hd5_read_at(int handle, unsigned long long offset,
                void *buf, size_t len);

/* Parse the superblock: version, end-of-file address, root-group
 * object-header address. Null out-pointers are rejected. */
int hd5_superblock(int handle, unsigned char *version,
                   unsigned long long *eof_at,
                   unsigned long long *root_at);

/* Human-readable text for the last error. Never NULL. */
const char *hd5_last_error(void);

/* List a group's links: NUL-separated names in buf, *count names.
 * Returns HD5_NO_SPACE when cap is short (count still reports the
 * total). group_path like "/a/b"; "" and "/" mean the root group. */
int hd5_list_names(int handle, const char *group_path,
                   char *buf, size_t cap, int *count);

/* List an object's attribute names: NUL-separated names in buf,
 * *count names. obj_path like "/a/b"; "" and "/" mean the root group.
 * Returns HD5_NO_SPACE when cap is short (count still reports the
 * total). */
int hd5_list_attrs(int handle, const char *obj_path,
                   char *buf, size_t cap, int *count);

/* Size in bytes of one attribute value (*size). Scalar values only;
 * present-but-unreadable data reports HD5_UNSUPPORTED. */
int hd5_attr_size(int handle, const char *obj_path, const char *name,
                  unsigned long long *size);

/* Copy one attribute value into buf. len must equal the size from
 * hd5_attr_size exactly; anything else is HD5_NO_SPACE. */
int hd5_read_attr(int handle, const char *obj_path, const char *name,
                  void *buf, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* HD5_SPOT_H */
