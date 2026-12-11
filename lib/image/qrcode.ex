defmodule Image.QRCode do
  @moduledoc """
  Encode and decode QR codes via NIF bindings.

  Encoding is provided by [nayuki/QR-Code-generator](https://github.com/nayuki/QR-Code-generator)
  (MIT). Decoding is provided by [dlbeer/quirc](https://github.com/dlbeer/quirc) (ISC).
  Both libraries are vendored under `c_src/` and statically linked into the NIF.

  The standard image type for both input and output is `t:Vix.Vips.Image.t/0`.
  Conversion to and from the raw module/grayscale buffers required by the
  underlying C libraries is performed implicitly.

  The primary API is `encode/2` and `decode/1`. Both return `{:ok, value}`
  or `{:error, %Image.Error{}}`; match on the error's `:reason`
  (`:invalid_option`, `:invalid_argument`, `:data_too_long`, …) rather than
  its message.

  """

  alias Image.QRCode.Nif
  alias Vix.Vips.Image, as: Vimage
  alias Vix.Vips.Operation

  @ecc_levels %{low: 0, medium: 1, quartile: 2, high: 3}
  @valid_ecc Map.keys(@ecc_levels)

  @default_options [
    ecc: :medium,
    version_min: 1,
    version_max: 40,
    mask: :auto,
    boost_ecc: true,
    scale: 4,
    quiet: 4
  ]

  @known_options Keyword.keys(@default_options)

  # quirc reports the ECC level as the two format-information bits of the
  # QR specification (M=0, L=1, H=2, Q=3), which is not the order used for
  # the :ecc option of encode/2.
  @decoded_ecc_levels %{0 => :medium, 1 => :low, 2 => :high, 3 => :quartile}

  # quirc reports the highest-valued data segment type as a bit flag, or 0
  # when the code holds no data segment.
  @decoded_data_types %{1 => :numeric, 2 => :alphanumeric, 4 => :byte, 8 => :kanji}

  # What each option accepts, for the message of an :invalid_option error.
  @expected_values %{
    ecc: "one of :low, :medium, :quartile or :high",
    version_min: "an integer in 1..40",
    version_max: "an integer in 1..40",
    mask: ":auto or an integer in 0..7",
    boost_ecc: "a boolean",
    scale: "a positive integer",
    quiet: "a non-negative integer"
  }

  @typedoc "Error correction level."
  @type ecc :: :low | :medium | :quartile | :high

  @typedoc """
  The highest-valued data segment type in a decoded QR code, or `nil` when
  the code holds no data segment.
  """
  @type data_type :: :numeric | :alphanumeric | :byte | :kanji | nil

  @typedoc """
  A successfully decoded QR code. `:ecc_level` uses the same atoms as the
  `:ecc` option of `encode/2`.
  """
  @type decoded :: %{
          payload: binary(),
          version: 1..40,
          ecc_level: ecc(),
          mask: 0..7,
          data_type: data_type(),
          eci: non_neg_integer(),
          corners:
            {{integer(), integer()}, {integer(), integer()}, {integer(), integer()},
             {integer(), integer()}}
        }

  @doc """
  Encodes `text` as a QR code image.

  ### Arguments

  * `text` is a `t:String.t/0` to encode. It is written as a single segment:
    numeric mode when it holds only digits, alphanumeric mode when it holds
    only characters from the QR alphanumeric set, and byte mode otherwise.

  ### Options

  * `:ecc` is the error correction level. One of `:low`, `:medium`, `:quartile`,
    `:high`. The default is `:medium`.

  * `:version_min` is the minimum QR version (size). An integer in `1..40`.
    The default is `1`.

  * `:version_max` is the maximum QR version (size). An integer in `1..40`.
    The default is `40`.

  * `:mask` is the data mask pattern. `:auto` selects the optimal mask (the
    default), or an integer in `0..7` to force a specific mask.

  * `:boost_ecc` is a boolean. When `true`, the encoder may upgrade the ECC
    level beyond `:ecc` if the chosen version has spare capacity. The default
    is `true`.

  * `:scale` is the pixel size of each QR module in the rendered image. A
    positive integer. The default is `4`.

  * `:quiet` is the quiet-zone width in modules surrounding the code. A
    non-negative integer. The default is `4` (the QR specification minimum).

  ### Returns

  * `{:ok, image}` where `image` is a single-band 8-bit `t:Vix.Vips.Image.t/0`
    with `0` for dark modules and `255` for light modules.

  * `{:error, %Image.Error{reason: :data_too_long}}` when `text` does not
    fit in a QR code of `:version_max` at the requested ECC level, or

  * `{:error, %Image.Error{reason: :invalid_option}}` when an option is
    unknown or its value is invalid; `:value` holds the `{option, value}`
    pair, or

  * `{:error, %Image.Error{reason: :invalid_argument}}` when `text` is not
    a string, or

  * `{:error, %Image.Error{}}` with another reason when the NIF or libvips
    fails.

  ### Examples

      iex> {:ok, image} = Image.QRCode.encode("HELLO")
      iex> Vix.Vips.Image.bands(image)
      1

      iex> {:error, %Image.Error{reason: :data_too_long}} =
      ...>   Image.QRCode.encode(String.duplicate("x", 10_000), version_max: 5)

      iex> {:error, %Image.Error{reason: :invalid_option, value: {:ecc, :bogus}}} =
      ...>   Image.QRCode.encode("HELLO", ecc: :bogus)

  """
  @spec encode(String.t(), keyword()) :: {:ok, Vimage.t()} | {:error, Image.Error.t()}
  def encode(text, options \\ [])

  def encode(text, options) when is_binary(text) and is_list(options) do
    with :ok <- validate_options(options),
         options = Keyword.merge(@default_options, options),
         :ok <- validate_version_range(options[:version_min], options[:version_max]),
         {:ok, size, modules} <- nif_encode(text, options) do
      render(modules, size, options[:scale], options[:quiet])
    end
  end

  def encode(text, options) when is_binary(text) do
    {:error,
     %Image.Error{
       reason: :invalid_option,
       operation: :encode,
       value: options,
       message: "Options must be a keyword list, got: #{inspect(options)}"
     }}
  end

  def encode(text, _options) do
    {:error,
     %Image.Error{
       reason: :invalid_argument,
       operation: :encode,
       value: text,
       message: "The text to encode must be a string, got: #{inspect(text)}"
     }}
  end

  @doc """
  Decodes any QR codes present in `image`.

  The image is implicitly converted to single-band 8-bit grayscale before
  being passed to the decoder. Inputs of any colourspace, band format, or
  band count are accepted.

  ### Arguments

  * `image` is any `t:Vix.Vips.Image.t/0`.

  ### Returns

  * `{:ok, decoded}` where `decoded` is a list of `t:decoded/0` maps. The
    list is empty when no codes are detected.

  * `{:error, %Image.Error{}}` when `image` is not a `t:Vix.Vips.Image.t/0`
    (reason `:invalid_argument`), or when libvips or the decoder fails.

  ### Examples

      iex> {:ok, image} = Image.QRCode.encode("HELLO")
      iex> {:ok, [%{payload: "HELLO"}]} = Image.QRCode.decode(image)

      iex> {:error, %Image.Error{reason: :invalid_argument}} = Image.QRCode.decode(nil)

  """
  @spec decode(Vimage.t()) :: {:ok, [decoded()]} | {:error, Image.Error.t()}
  def decode(%Vimage{} = image) do
    with {:ok, buffer, width, height} <- to_grayscale_buffer(image) do
      nif_decode(buffer, width, height)
    end
  end

  def decode(other) do
    {:error,
     %Image.Error{
       reason: :invalid_argument,
       operation: :decode,
       value: other,
       message: "Expected a Vix.Vips.Image.t(), got: #{inspect(other)}"
     }}
  end

  ## Internal

  defp to_grayscale_buffer(%Vimage{} = image) do
    result =
      with {:ok, gray} <- Operation.colourspace(image, :VIPS_INTERPRETATION_B_W),
           {:ok, gray} <- ensure_single_band(gray),
           {:ok, gray} <- Operation.cast(gray, :VIPS_FORMAT_UCHAR),
           {:ok, bytes} <- Vimage.write_to_binary(gray) do
        {:ok, bytes, Vimage.width(gray), Vimage.height(gray)}
      end

    wrap_error(result, :decode)
  end

  defp ensure_single_band(%Vimage{} = image) do
    if Vimage.bands(image) == 1 do
      {:ok, image}
    else
      Operation.extract_band(image, 0, n: 1)
    end
  end

  defp render(modules, size, scale, quiet) do
    buffer = render_grayscale(modules, size, scale, quiet)
    side = (size + 2 * quiet) * scale

    buffer
    |> Vimage.new_from_binary(side, side, 1, :VIPS_FORMAT_UCHAR)
    |> wrap_error(:encode)
  end

  defp render_grayscale(modules, size, scale, quiet) do
    side = (size + 2 * quiet) * scale

    for y <- 0..(side - 1), x <- 0..(side - 1), into: <<>> do
      my = div(y, scale) - quiet
      mx = div(x, scale) - quiet

      if my in 0..(size - 1) and mx in 0..(size - 1) and
           :binary.at(modules, my * size + mx) == 1 do
        <<0>>
      else
        <<255>>
      end
    end
  end

  defp validate_options([]) do
    :ok
  end

  defp validate_options([{key, value} | rest]) when key in @known_options do
    with :ok <- validate_option(key, value) do
      validate_options(rest)
    end
  end

  defp validate_options([{key, value} | _rest]) when is_atom(key) do
    {:error,
     %Image.Error{
       reason: :invalid_option,
       operation: :encode,
       value: {key, value},
       message: "Unknown option #{inspect(key)}. Valid options are #{inspect(@known_options)}"
     }}
  end

  defp validate_options([element | _rest]) do
    {:error,
     %Image.Error{
       reason: :invalid_option,
       operation: :encode,
       value: element,
       message: "Options must be a keyword list, found: #{inspect(element)}"
     }}
  end

  defp validate_option(:ecc, value) when value in @valid_ecc do
    :ok
  end

  defp validate_option(key, value)
       when key in [:version_min, :version_max] and is_integer(value) and value in 1..40 do
    :ok
  end

  defp validate_option(:mask, value)
       when value == :auto or (is_integer(value) and value in 0..7) do
    :ok
  end

  defp validate_option(:boost_ecc, value) when is_boolean(value) do
    :ok
  end

  defp validate_option(:scale, value) when is_integer(value) and value > 0 do
    :ok
  end

  defp validate_option(:quiet, value) when is_integer(value) and value >= 0 do
    :ok
  end

  defp validate_option(key, value) do
    {:error,
     %Image.Error{
       reason: :invalid_option,
       operation: :encode,
       value: {key, value},
       message:
         "Invalid option #{inspect(key)}: #{inspect(value)}. " <>
           "Expected #{Map.fetch!(@expected_values, key)}"
     }}
  end

  defp validate_version_range(version_min, version_max) when version_min <= version_max do
    :ok
  end

  defp validate_version_range(version_min, version_max) do
    {:error,
     %Image.Error{
       reason: :invalid_option,
       operation: :encode,
       value: {:version_max, version_max},
       message:
         "Invalid option :version_max: #{version_max} is less than :version_min #{version_min}"
     }}
  end

  defp nif_encode(text, options) do
    ecc = Map.fetch!(@ecc_levels, options[:ecc])
    mask = mask_to_int(options[:mask])
    boost_ecc = bool_to_int(options[:boost_ecc])
    version_min = options[:version_min]
    version_max = options[:version_max]

    case Nif.encode(text, ecc, version_min, version_max, mask, boost_ecc) do
      {:ok, size, modules} ->
        {:ok, size, modules}

      {:error, :encode_failed} ->
        {:error,
         %Image.Error{
           reason: :data_too_long,
           operation: :encode,
           value: text,
           message:
             "The text does not fit in a QR code of version #{version_max} or smaller " <>
               "at error correction level #{inspect(options[:ecc])}"
         }}

      {:error, reason} ->
        {:error, nif_error(reason, :encode)}
    end
  end

  defp nif_decode(buffer, width, height) do
    case Nif.decode(buffer, width, height) do
      {:ok, decoded} -> {:ok, Enum.map(decoded, &decoded_to_atoms/1)}
      {:error, reason} -> {:error, nif_error(reason, :decode)}
    end
  end

  defp decoded_to_atoms(%{ecc_level: ecc_level, data_type: data_type} = decoded) do
    %{
      decoded
      | ecc_level: Map.fetch!(@decoded_ecc_levels, ecc_level),
        data_type: Map.get(@decoded_data_types, data_type)
    }
  end

  defp nif_error(:alloc_failed, operation) do
    %Image.Error{
      reason: :alloc_failed,
      operation: operation,
      message: "Memory allocation failed in the QR code NIF"
    }
  end

  defp nif_error(:invalid_size, operation) do
    %Image.Error{
      reason: :invalid_size,
      operation: operation,
      message: "The grayscale buffer size does not match the image dimensions"
    }
  end

  defp nif_error(reason, operation) do
    Image.Error.wrap(reason, operation: operation)
  end

  defp wrap_error({:error, raw}, operation) do
    {:error, Image.Error.wrap(raw, operation: operation)}
  end

  defp wrap_error(result, _operation) do
    result
  end

  defp mask_to_int(:auto) do
    -1
  end

  defp mask_to_int(mask) do
    mask
  end

  defp bool_to_int(true) do
    1
  end

  defp bool_to_int(false) do
    0
  end
end
