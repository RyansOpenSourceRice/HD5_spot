#!/usr/bin/env python3
# Copyright 2026 Ryan
# SPDX-License-Identifier: Apache-2.0
#
# Build the attribute oracle fixture (attr.h5) with h5py.
# libver='earliest' pins the on-disk encoding the reader supports:
# superblock v0, version-1 object headers, version-1 attribute
# messages in continuation blocks. Scalar little-endian integer and
# float attributes are readable; the string and array attributes pin
# the honest refusals.
"""Usage: make_attr_fixtures.py <out.h5>"""

import sys

import h5py
import numpy as np


def main(path: str) -> None:
    with h5py.File(path, "w", libver="earliest") as f:
        f.attrs["root_int"] = np.int64(42)
        f.attrs["root_flt"] = np.float64(2.5)
        ds = f.create_dataset(
            "dset", data=np.arange(6, dtype="<i4").reshape(2, 3)
        )
        ds.attrs["scale"] = np.float64(0.5)
        # Variable-length string: class 3, Unsupported, never misread.
        ds.attrs["units"] = "mm"
        # Rank-1 array: scalar-only reads refuse it.
        ds.attrs["vec"] = np.arange(3, dtype="<i4")


if __name__ == "__main__":
    main(sys.argv[1])
