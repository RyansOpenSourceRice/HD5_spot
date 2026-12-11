# MAINTAINERS.md

> Scope, ownership, and what this project does not do.

## Maintainer

- **Ryan** (`RyansOpenSourceRice` on GitHub) — sole maintainer.

## Scope

`HDF5_spot` is a pure-Ada HDF5 reader/writer with a C API, built to SPARK
assurance starting at Silver. Phase 1 is subset read-only with streaming
I/O; the roadmap carries it toward a full reader/writer.

## What this project does

- Reads HDF5 superblocks (v0/v2/v3) and locates contiguous LE
  integer/float datasets through a streaming, caller-chunked API.
- Exposes a stable C ABI (`hdf5_open`, `hdf5_close`, `hdf5_read_at`,
  `hdf5_superblock`, `hdf5_last_error`) with error codes, never exceptions.
- Proves absence of run-time errors with GNATprove Silver from day one;
  raises the assurance bar in later milestones.

## What this project does not do

- **Does not wrap `libhdf5`.** This is an independent implementation, not
  a binding. Interop is verified by differential oracle, not by linking.
- **Does not read chunked, compressed, compact, or attribute-heavy files
  yet.** Those return `Unsupported` until their roadmap phase lands.
- **Does not write files yet.** The writer shapes are published API;
  the implementation arrives at v0.4.0.
- **Does not accept funding, sponsorships, or patronage.**
- **Does not run scheduled CI on shared runners.** CI is event-driven
  (push, pull request); Renovate's dependency dashboard is the only
  scheduled surface.

## Path to becoming a co-maintainer

Co-maintainership opens when v1.0.0 stabilizes: sustained, reviewed
contributions plus a demonstrated grasp of the SPARK proof story.
Until then, forks carry their own maintenance.

## Reporting issues

Open an issue on GitHub. Parser edge cases should include the smallest
reproducing file or synthetic buffer; vulnerabilities follow `SECURITY.md`
(private advisory first, never a public issue).

## Licensing

Apache-2.0 (see `LICENSE`), chosen for libraries to maximize downstream
adoption, including commercial use.
