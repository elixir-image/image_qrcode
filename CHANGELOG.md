# Changelog

## [v0.2.0] — 2026-12-11

### Breaking changes

* `Image.QRCode.encode/2` and `Image.QRCode.decode/1` return `{:error, %Image.Error{}}` in place of bare atoms and tuples. Reasons are `:invalid_option` (with the `{option, value}` pair in `:value`), `:invalid_argument` and `:data_too_long` (formerly `:encode_failed`).

* `image_qrcode` now depends on `image ~> 1.0`, which defines `Image.Error`. Unknown options, malformed option lists, non-string text and non-image input now return errors instead of being ignored or raising `FunctionClauseError`.

* `Image.QRCode.decode/1` reports `:ecc_level` with the atoms of the `:ecc` option of `encode/2`, and `:data_type` as `:numeric`, `:alphanumeric`, `:byte` or `:kanji`. Both were quirc's raw integers, and its ECC order (M, L, H, Q) did not match `encode/2`.

### Added

* Precompiled NIF artefacts for NIF 2.18 (OTP 29) alongside NIF 2.17 (OTP 26–28), for every Linux and macOS target.

### Fixed

* The README and the v0.1.0 notes no longer claim Windows support, which was never built. Windows waits on a Windows build of `:vix`.

## [v0.1.0] — 2026-05-02

### Highlights

* `Image.QRCode.encode/2` — encodes a string to a `Vix.Vips.Image.t/0` QR code with configurable error-correction level, version range, mask, scale and quiet-zone width.

* `Image.QRCode.decode/1` — decodes any QR codes in a `Vix.Vips.Image.t/0`, with implicit conversion of arbitrary colourspaces and band formats to single-band 8-bit grayscale.

* NIF binding implemented over the vendored [nayuki/QR-Code-generator](https://github.com/nayuki/QR-Code-generator) (encoder, MIT) and [dlbeer/quirc](https://github.com/dlbeer/quirc) (decoder, ISC) C libraries. Both encoder and decoder run on dirty CPU schedulers and are safe under concurrent invocation.

* Precompiled NIF artefacts published for Linux (gnu/musl × x86_64/aarch64/ armv7) and macOS (x86_64/arm64) via `cc_precompiler`.
