# Security Policy

## Supported

`hdf5_spot` 0.14.x receives security fixes. The realistic target as a solo
maintainer is a fix within 1 month of disclosure; the hard ceiling is
100 days. Exceeding the ceiling is treated as a breach of this policy.

## Reporting

Open a private security advisory on GitHub or contact the maintainer
(see MAINTAINERS.md). Do not open public issues for vulnerabilities.
Target first response: 72 hours.

## Parser hardening

The reader is written for untrusted input: the file under test is
attacker-controlled by definition.

- Every length and offset is validated before use; short or wrapped
  ranges are errors, never partial reads.
- Unknown or out-of-scope structures return `Unsupported`; the library
  prefers refusing a file to misreading it.
- No dynamic allocation on the parse path; all buffers are caller-owned
  and fixed-size.
- The C boundary catches all exceptions; no Ada exception crosses into C.
- Malformed-input coverage lives in the `tests.gpr` drivers and grows
  with each new format structure.

## AI-use disclosure

Portions of this project were written with AI-assistant support; the
maintainer reviews and owns every merged line. CI (build, tests,
GNATprove Silver) is the verification gate, not the assistant's word.
