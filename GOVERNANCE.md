# GOVERNANCE.md

> How this project is run. Free and open source, no premium tier.

## Status

Solo-maintained public library. Decisions are made by the maintainer
(see `MAINTAINERS.md`); discussion happens in GitHub issues and pull
request reviews.

## Goals

1. A correct, streaming-first HDF5 reader/writer in Ada, usable from C.
2. Machine-checked assurance: SPARK Silver now, higher levels per the
   roadmap — claims never exceed what `gnatprove` proves.
3. Honest scope: the README, SPECIFICATION, and ROADMAP always say what
   works and what does not. `Unsupported` is a valid, tested answer.

## Scope and values

- Correctness over coverage: a rejected file beats a misread file.
- Streaming over convenience: no whole-file loads, at any scale.
- Proof over promises: assurance claims track the CI gate, not intent.
- Neutral, factual communication: changes are described plainly, with
  no promotional register, from any author.

## Roles

- **Maintainer (Ryan):** architecture, merges, releases, security triage.
- **Contributors:** issues, pull requests, oracle corpora, docs. Large
  changes should open an issue first so the SPECIFICATION delta can be
  agreed before code exists.
- **Downstream users:** owed a stable C ABI once v1.0.0 lands; until
  then, minor versions may reshape Ada-internal APIs. The `hdf5_*` C
  names were stable from v0.1.0 through v0.13.0 and changed once, in
  the v0.14.0 HDF5 rename; they are stable again from v0.14.0.

## Decision process

Small fixes merge on maintainer review. Contract changes (new format
coverage, ABI additions, assurance-level changes) require a
SPECIFICATION delta plus CHANGELOG entry in the same change, and land
through `dev` into `main` via squash-merge with green CI.

## Money and tiers

There is no paid tier, no enterprise edition, and no donation path.
Features ship to everyone or they do not ship.
