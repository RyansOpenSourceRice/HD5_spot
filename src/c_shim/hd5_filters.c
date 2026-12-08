/* Copyright 2026 Ryan
 * SPDX-License-Identifier: Apache-2.0
 *
 * hd5_filters.c - C shim for chunk filter decompression (v0.6.2).
 * Outside the SPARK boundary by design: zlib and byte shuffling
 * live here, parsing stays in SPARK Ada units. See DESIGN.md.
 */
#include <stddef.h>
#include <zlib.h>

int hd5_inflate(const unsigned char *in, unsigned long in_len,
                unsigned char *out, unsigned long *out_len)
{
   uLongf dest = 0;
   int rc;
   if (!in || !out || !out_len)
      return -1;
   if (in_len == 0 || *out_len == 0)
      return -1;
   dest = (uLongf)*out_len;
   rc = uncompress(out, &dest, in, (uLong)in_len);
   if (rc != Z_OK)
      return rc == Z_OK ? 0 : rc != 0 ? rc : -1;
   *out_len = (unsigned long)dest;
   return 0;
}

void hd5_unshuffle(const unsigned char *in, unsigned char *out,
                   unsigned long nbytes, unsigned elem_size)
{
   unsigned long n_elems;
   unsigned long e, i;
   if (!in || !out || elem_size == 0 || nbytes == 0)
      return;
   if (nbytes % elem_size != 0)
      return;
   n_elems = nbytes / elem_size;
   for (e = 0; e < elem_size; e++) {
      for (i = 0; i < n_elems; i++) {
         out[i * elem_size + e] = in[e * n_elems + i];
      }
   }
}
