# Changelog

All notable changes to `hd5_spot` are documented here.
Format follows Keep a Changelog; versioning follows SemVer.

## [Unreleased]

### Added

- Phase-1 subset scaffold: `Hd5_Spot` root types, `Superblock` (v0/v2/v3),
  `Dataset` (v1 object-header walk, contiguous LE locate, streaming plan),
  `Stream_File` backend, `Writer` API shape, `C_API`
  (`hd5_open/close/read_at/superblock/last_error`).
- Governance set: README, SPECIFICATION, DESIGN, ROADMAP, MAINTAINERS,
  GOVERNANCE, CITATION.cff, SECURITY, AGENTS, THIRD_PARTY_NOTICES,
  project ontology, CI (pre-commit gate, build-test-prove, sast,
  Scorecard).

## [0.1.0] - 2026-12-07

### Added

- Initial public commit. Early-build subset, read-only; writer returns
  `Unsupported`. See README early-build notice and ROADMAP.
