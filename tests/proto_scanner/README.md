# Scanner fixtures

Each row in manifest.tsv names one XML file relative to this directory.
The line and rule columns describe bwl, not the upstream diagnostic:

- 0 and ok mean a valid document. Case 59 is valid because requests and
  events have separate opcode and since sequences.
- Otherwise expect the first diagnostic at the given one-based line, with
  the exact code from SpecRule.code. For an unclosed element use the
  innermost open tag (01). For a mismatched close use the closing tag (02).
  The second XML declaration already violates the document grammar (04).
- A malformed numeric spelling is number. For a decimal version or since
  outside its range, use version or since. Invalid enum values use number.
- The upstream column records wayland-scanner 1.26.0 --strict private-code.
  Use a regular input file: the scanner seeks back after validating the DTD.
  A warning with exit 0 is accept; a nonzero exit or abort is reject.

Read XML as bytes. Cases 63 and 64 exercise CRLF and a UTF-8 BOM.
