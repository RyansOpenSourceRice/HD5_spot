# AGENTS.md

Instructions for agentic coding contributors (humans: see README.md).

## Commands

```sh
alr build
alr test
alr exec -- gprbuild -P examples/examples.gpr
alr exec -- ./tests/e2e_oracle.sh   # needs h5import h5dump h5ls python3+h5py
alr exec -- gnatprove -P hdf5_spot.gpr --mode=silver --level=2 --checks-as-errors=on
```

## Rules

- Ada 2022, `SPARK_Mode => On` on every parsing unit (`Superblock`,
  `Dataset`, `Writer`, root). `Stream_File` and `C_API` stay
  `SPARK_Mode => Off` with the DESIGN.md rationale; do not move parsing
  into them.
- Streaming only: no whole-file loads, no per-element allocation, no new
  exceptions on any API path. New format coverage returns `Unsupported`
  until it is implemented and tested.
- Public API changes require a `SPECIFICATION.md` delta + CHANGELOG entry
  in the same change. Architecture changes update `DESIGN.md` too.
- End-to-end testing is a standing rule: unit drivers plus temp-file
  round-trips now, differential oracle against third-party-produced
  fixtures from v0.3.0. Unit-only coverage needs a stated reason.
- Keep root files discoverable; the DESIGN.md budget note covers the
  governance overflow — do not "fix" it by moving required files.
- After finishing code work: push branch + create/update PR automatically.
  Prefer GitHub MCP for push/PR when CLI git lacks credentials.
- Neutral, factual voice in all shipped text. First name only.
  No secrets, tokens, or personal data in any committed file.
