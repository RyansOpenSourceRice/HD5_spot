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
 * Dense groups stream from the fractal heap/v2 B-tree, so the count
 * is not capped. Returns HD5_NO_SPACE when cap is short (count still
 * reports the exact total). group_path like "/a/b"; "" and "/" mean
 * the root group. */
int hd5_list_names(int handle, const char *group_path,
                   char *buf, size_t cap, int *count);

/* List an object's attribute names: NUL-separated names in buf,
 * *count names. Dense attributes stream from the fractal heap/v2
 * B-tree, so the count is not capped. obj_path like "/a/b"; "" and
 * "/" mean the root group. Returns HD5_NO_SPACE when cap is short
 * (count still reports the exact total). */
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

/* Multi-object write (file-level equivalent of H5Fcreate + H5Gcreate +
 * H5Dcreate/H5Dwrite for contiguous LE integer/float datasets): v2
 * superblock, one object header per group (B-tree, SNOD, heap sized
 * for its links), one v1 dataset header per dataset, then each value
 * streamed from its data pointer. groups holds ngroups full group
 * paths (no leading slash, e.g. "grp/sub"; parents auto-create like
 * h5py); datasets holds ndatasets specs in any order (children sort
 * by name bytes). dtype_class is 0 (signed int), 1 (float),
 * 2 (unsigned int); each len must equal its exact product and be at
 * most 1 MiB (HD5_NO_SPACE above). Empty groups, over-cap links, and
 * metadata above 64 KiB report HD5_UNSUPPORTED. Existing files are
 * truncated; partial files may remain on HD5_IO_ERROR.
 *
 * Zero-initialise the struct (e.g. memset) before filling it: fields
 * appended after a release default to contiguous and unfiltered when
 * zero, and a nonzero chunk_rank or chunk_filter that does not
 * describe a valid request is rejected. */
struct hd5_dataset_spec {
  const char *path;
  int rank;
  unsigned long long dims[8];
  int dtype_class;
  int dtype_size;
  const void *data;
  unsigned long long len;
  /* Chunking property (H5Pset_chunk equivalent). chunk_rank = 0 keeps
   * the dataset contiguous; otherwise chunk_rank must equal rank and
   * chunk_dims holds one chunk size per dimension, each dividing its
   * dimension exactly. At most 64 chunks per dataset and at most 1 MiB
   * per chunk; partial-edge chunks are not written yet. */
  int chunk_rank;
  unsigned long long chunk_dims[8];
  /* Filter pipeline (H5Pset_shuffle/H5Pset_deflate equivalent, v0.10.0).
   * chunk_filter is one of HD5_FILTER_*; chunk_level is the zlib level
   * 0..9 and is meaningful only for deflate/combined (4 is the
   * h5py/libhdf5 norm). Filters require a chunked dataset: a nonzero
   * filter with chunk_rank = 0 is HD5_BAD_LAYOUT. */
  int chunk_filter;
  int chunk_level;
};

#define HD5_FILTER_NONE 0
#define HD5_FILTER_SHUFFLE 1
#define HD5_FILTER_DEFLATE 2
#define HD5_FILTER_SHUFFLE_DEFLATE 3

int hd5_write_multi_file(const char *file,
                         const char *const *groups, size_t ngroups,
                         const struct hd5_dataset_spec *datasets,
                         size_t ndatasets);

/* One scalar attribute created with the file (H5Acreate/H5Awrite
 * equivalent, creation-time only). target names the object: "" is the
 * root, otherwise a group or dataset path. name is 1..255 bytes;
 * dtype_class is 0 (signed int), 1 (float), 2 (unsigned int);
 * dtype_size is int 1/2/4/8 or float 4/8; value points at
 * dtype_size little-endian bytes. At most 8 attributes per object and
 * 64 per file; names above 255 bytes, values above 64 bytes, dense
 * write storage, and in-place append report HD5_UNSUPPORTED. */
struct hd5_attr_spec {
  const char *target;
  const char *name;
  int dtype_class;
  int dtype_size;
  const void *value;
};

int hd5_write_multi_file_attrs(const char *file,
                               const char *const *groups, size_t ngroups,
                               const struct hd5_dataset_spec *datasets,
                               size_t ndatasets,
                               const struct hd5_attr_spec *attrs,
                               size_t nattrs);

/* Create a new file with one contiguous dataset: v2 superblock, root
 * group with one link (name, no slashes), then len value bytes
 * streamed from data. dims holds rank current sizes; dtype_class is
 * 0 (signed int), 1 (float), 2 (unsigned int); dtype_size the element
 * size (int 1/2/4/8, float 4/8). len must equal the exact product;
 * values above 1 MiB report HD5_NO_SPACE. Existing files are
 * truncated; partial files may remain on HD5_IO_ERROR. */
int hd5_write_dataset_file(const char *path, const char *name,
                           int rank, const unsigned long long *dims,
                           int dtype_class, int dtype_size,
                           const void *data, unsigned long long len);

#ifdef __cplusplus
}
#endif

#endif /* HD5_SPOT_H */
