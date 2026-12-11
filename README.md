# Image.QRCode

QR code encoding and decoding for the [Image](https://hex.pm/packages/image) library, implemented as a NIF over two small, vendored C libraries: [nayuki/QR-Code-generator](https://github.com/nayuki/QR-Code-generator) for encoding and [dlbeer/quirc](https://github.com/dlbeer/quirc) for decoding. Both work on `Vix.Vips.Image` values, so a QR code goes straight into or out of an Image pipeline.

## Features

* **Encoding** — `Image.QRCode.encode/2` renders a string as a single-band 8-bit image, with options for error correction level, version range, mask, module size and quiet zone.

* **Decoding** — `Image.QRCode.decode/1` finds and decodes every QR code in an image of any colourspace, band format or band count, returning the payload, version, error correction level, data type and corner coordinates of each.

* **Structured errors** — every function returns `{:ok, value}` or `{:error, %Image.Error{}}`, with a `:reason` atom to match on.

* **Precompiled NIFs** — artefacts for Linux and macOS on NIF 2.17 (OTP 26–28) and 2.18 (OTP 29), so no C toolchain is needed on those platforms.

* **Safe under concurrency** — the encoder and decoder share no mutable state and run on dirty CPU schedulers.

## Supported Elixir and OTP versions

`image_qrcode` supports **Elixir 1.17** and later on **OTP 26** and later.

## Installation

Add `:image_qrcode` to your `mix.exs` dependencies:

```elixir
def deps do
  [
    {:image_qrcode, "~> 0.2"}
  ]
end
```

Both `image_qrcode` and its `:vix` dependency ship as precompiled NIFs, so no C toolchain is required on:

* **macOS** — x86_64 and arm64.

* **Linux** — x86_64 and aarch64 (gnu and musl), and armv7 (gnu).

On any other target, or if the precompiled download fails, `mix deps.compile` builds the NIF from the vendored sources, which needs a C11 compiler and `make`. `:vix` bundles its own `libvips`, so a system-wide libvips is not required either.

Windows is not supported: `:vix` has no Windows build (see [vix issue #79](https://github.com/akash-akya/vix/issues/79)), so `image_qrcode` cannot be compiled there until it does.

## Quick start

Encode a string, then decode it again:

```elixir
iex> {:ok, image} = Image.QRCode.encode("https://example.com")
iex> {Vix.Vips.Image.width(image), Vix.Vips.Image.bands(image)}
{132, 1}
iex> {:ok, [decoded]} = Image.QRCode.decode(image)
iex> decoded.payload
"https://example.com"
```

The image is an ordinary `Vix.Vips.Image`, so Image can write it, and a QR code in any image Image can open can be decoded:

```elixir
iex> {:ok, image} = Image.QRCode.encode("https://example.com")
iex> {:ok, _image} = Image.write(image, "/tmp/qr.png")
iex> {:ok, opened} = Image.open("/tmp/qr.png")
iex> {:ok, [%{payload: payload}]} = Image.QRCode.decode(opened)
iex> payload
"https://example.com"
```

## Encoding

`Image.QRCode.encode/2` returns a single-band 8-bit image with `0` for dark modules and `255` for light ones. The common options are:

* **`:ecc`** — the error correction level, `:low`, `:medium`, `:quartile` or `:high`. The default is `:medium`.

* **`:scale`** — pixels per QR module. The default is `4`.

* **`:quiet`** — the quiet-zone width in modules. The default is `4`, the QR specification minimum.

* **`:version_min` and `:version_max`** — the range of QR versions (sizes) to choose from, each in `1..40`.

* **`:mask`** — `:auto` (the default) or a mask pattern in `0..7`.

* **`:boost_ecc`** — when `true` (the default), the encoder raises the error correction level if the chosen version has room to spare.

```elixir
iex> {:ok, image} = Image.QRCode.encode("HELLO", scale: 10, quiet: 2)
iex> Vix.Vips.Image.width(image)
250
```

## Decoding

`Image.QRCode.decode/1` converts its input to 8-bit grayscale itself, so RGB, RGBA, float and multi-band images are all accepted. It returns a list with one map per QR code found, which is empty when there is none. Each map holds:

* **`:payload`** — the decoded data, as a binary.

* **`:version`** — the QR version, in `1..40`.

* **`:ecc_level`** — the error correction level, using the same atoms as the `:ecc` option of `encode/2`.

* **`:mask`** — the mask pattern, in `0..7`.

* **`:data_type`** — the highest-valued data segment type: `:numeric`, `:alphanumeric`, `:byte` or `:kanji`.

* **`:eci`** — the Extended Channel Interpretation, or `0` when none is given.

* **`:corners`** — the four corners of the code in image coordinates, clockwise from the top left.

```elixir
iex> {:ok, image} = Image.QRCode.encode("https://example.com")
iex> {:ok, [decoded]} = Image.QRCode.decode(image)
iex> Map.take(decoded, [:version, :ecc_level, :data_type, :corners])
%{version: 2, ecc_level: :quartile, data_type: :byte, corners: {{16, 16}, {116, 16}, {116, 116}, {16, 116}}}
```

## Errors

Errors are `Image.Error` structs. Match on `:reason`, not on the message:

```elixir
iex> {:error, error} = Image.QRCode.encode("hello", ecc: :maximum)
iex> {error.reason, error.value}
{:invalid_option, {:ecc, :maximum}}
iex> error.message
"Invalid option :ecc: :maximum. Expected one of :low, :medium, :quartile or :high"
```

The reasons are `:invalid_option` for an unknown option or an invalid value, `:invalid_argument` for text that is not a string or input that is not an image, and `:data_too_long` when the text does not fit the largest permitted version.

## Concurrency

The encoder and decoder hold no shared mutable state, since each call allocates its own buffers, and the NIF runs on dirty CPU schedulers. Calls from many processes at once are therefore safe and run in parallel. The stress tests in `test/concurrency_test.exs`, tagged `:concurrency`, run 500 encode and decode round trips at high concurrency to check this.

## Documentation

* **[Image.QRCode](https://hexdocs.pm/image_qrcode/Image.QRCode.html)** — the API reference for `encode/2` and `decode/1`.

* **[Changelog](https://hexdocs.pm/image_qrcode/changelog.html)** — what changed in each release.

The full documentation is on [HexDocs](https://hexdocs.pm/image_qrcode).

## License

`image_qrcode` is released under the Apache-2.0 license, and vendors code under the MIT and ISC licenses; see [LICENSE.md](https://github.com/elixir-image/image_qrcode/blob/v0.2.0/LICENSE.md).
