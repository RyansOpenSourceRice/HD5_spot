# Changelog

All notable changes to `hd5_spot` are documented here.
Format follows Keep a Changelog; versioning follows SemVer.

## [Unreleased]

## [0.2.0] - 2026-12-07

### Added

- AUnit suites (`Superblock`, `Streaming`: 11 routines) with a text
  reporter runner; `alr test` builds and runs them.
- Three single-file examples: `open_info`, `read_chunk`, `stream_sum`.

### Fixed

- `Stream_File.Read_At` at offset 0 raised `Constraint_Error`
  (`Positive_Count (0)`); index now advances in 64 bits. Regression
  covered by the `zero-offset read` routine.

## [0.1.0] - 2026-12-07

### Added

- Phase-1 subset scaffold: `Hd5_Spot` root types, `Superblock` (v0/v2/v3),
  `Dataset` (v1 object-header walk, contiguous LE locate, streaming plan),
  `Stream_File` backend, `Writer` API shape, `C_API`
  (`hd5_open/close/read_at/superblock/last_error`).
- Governance set: README, SPECIFICATION, DESIGN, ROADMAP, MAINTAINERS,
  GOVERNANCE, CITATION.cff, SECURITY, AGENTS, THIRD_PARTY_NOTICES,
  project ontology, CI (pre-commit gate, build-test-prove, sast,
  Scorecard).
