defmodule Image.QRCodeTest do
  use ExUnit.Case, async: true
  doctest Image.QRCode

  alias Vix.Vips.Image, as: Vimage
  alias Vix.Vips.Operation

  describe "encode/2" do
    test "produces a single-band 8-bit Vimage" do
      assert {:ok, image} = Image.QRCode.encode("HELLO WORLD")
      assert Vimage.bands(image) == 1
      assert Vimage.format(image) == :VIPS_FORMAT_UCHAR
      assert Vimage.width(image) == Vimage.height(image)
    end

    test "respects scale and quiet options" do
      assert {:ok, image} = Image.QRCode.encode("HI", scale: 8, quiet: 2)
      # Smallest QR is 21 modules. With quiet=2 and scale=8 that's (21+4)*8 = 200.
      assert Vimage.width(image) == 200
    end

    test "honours version_max overflow" do
      huge = String.duplicate("x", 5_000)

      assert {:error, %Image.Error{reason: :data_too_long, operation: :encode} = error} =
               Image.QRCode.encode(huge, version_max: 5)

      assert error.message =~ "version 5 or smaller"
    end

    test "accepts every option at a valid value" do
      options = [
        ecc: :high,
        version_min: 2,
        version_max: 10,
        mask: 3,
        boost_ecc: false,
        scale: 2,
        quiet: 0
      ]

      assert {:ok, %Vimage{}} = Image.QRCode.encode("HELLO", options)
    end
  end

  describe "encode/2 errors" do
    @invalid_options [
      ecc: :bogus,
      ecc: nil,
      version_min: 0,
      version_min: 41,
      version_min: "1",
      version_max: 0,
      version_max: 41,
      mask: 8,
      mask: -1,
      mask: :none,
      boost_ecc: nil,
      boost_ecc: "true",
      scale: 0,
      scale: -1,
      scale: 1.5,
      quiet: -1,
      quiet: nil
    ]

    for {key, value} <- @invalid_options do
      test "rejects #{inspect(key)}: #{inspect(value)}" do
        key = unquote(key)
        value = unquote(Macro.escape(value))

        assert {:error, %Image.Error{reason: :invalid_option, operation: :encode} = error} =
                 Image.QRCode.encode("hi", [{key, value}])

        assert error.value == {key, value}
        assert error.message =~ "Invalid option #{inspect(key)}"
      end
    end

    test "rejects version_min greater than version_max" do
      assert {:error, %Image.Error{reason: :invalid_option, value: {:version_max, 3}} = error} =
               Image.QRCode.encode("hi", version_min: 5, version_max: 3)

      assert error.message =~ "less than :version_min 5"
    end

    test "rejects an unknown option" do
      assert {:error, %Image.Error{reason: :invalid_option, value: {:colour, :red}} = error} =
               Image.QRCode.encode("hi", colour: :red)

      assert error.message =~ "Unknown option :colour"
    end

    test "rejects options that are not a keyword list" do
      assert {:error, %Image.Error{reason: :invalid_option, value: :bogus}} =
               Image.QRCode.encode("hi", :bogus)

      assert {:error, %Image.Error{reason: :invalid_option, value: 1}} =
               Image.QRCode.encode("hi", [1, 2])

      assert {:error, %Image.Error{reason: :invalid_option, value: {"ecc", :low}}} =
               Image.QRCode.encode("hi", [{"ecc", :low}])
    end

    test "rejects text that is not a string" do
      for text <- [nil, :hello, 123, ~c"hello", %{}] do
        assert {:error, %Image.Error{reason: :invalid_argument, operation: :encode, value: ^text}} =
                 Image.QRCode.encode(text)
      end
    end

    test "every error is an exception that can be raised" do
      assert {:error, error} = Image.QRCode.encode("hi", ecc: :bogus)
      assert_raise Image.Error, ~r/Invalid option :ecc/, fn -> raise error end
    end
  end

  describe "decode/1" do
    test "round-trips a payload through a Vimage" do
      payload = "https://example.com/HELLO"
      assert {:ok, image} = Image.QRCode.encode(payload)
      assert {:ok, [decoded]} = Image.QRCode.decode(image)
      assert decoded.payload == payload
      assert decoded.version >= 1
    end

    test "decodes from an RGB image (implicit colourspace conversion)" do
      assert {:ok, gray} = Image.QRCode.encode("RGB-INPUT")
      assert {:ok, rgb} = Operation.colourspace(gray, :VIPS_INTERPRETATION_sRGB)
      assert Vimage.bands(rgb) == 3
      assert {:ok, [%{payload: "RGB-INPUT"}]} = Image.QRCode.decode(rgb)
    end

    test "returns empty list on a blank image" do
      assert {:ok, blank} =
               Vimage.new_from_binary(
                 :binary.copy(<<255>>, 100 * 100),
                 100,
                 100,
                 1,
                 :VIPS_FORMAT_UCHAR
               )

      assert {:ok, []} = Image.QRCode.decode(blank)
    end

    for ecc <- [:low, :medium, :quartile, :high] do
      test "reports ecc_level #{inspect(ecc)} as encoded" do
        ecc = unquote(ecc)
        assert {:ok, image} = Image.QRCode.encode("HELLO", ecc: ecc, boost_ecc: false)
        assert {:ok, [%{ecc_level: ^ecc}]} = Image.QRCode.decode(image)
      end
    end

    test "reports the data type as an atom" do
      for {payload, data_type} <- [
            {"0123456789", :numeric},
            {"HELLO WORLD", :alphanumeric},
            {"hello, world", :byte}
          ] do
        assert {:ok, image} = Image.QRCode.encode(payload)
        assert {:ok, [%{payload: ^payload, data_type: ^data_type}]} = Image.QRCode.decode(image)
      end
    end

    test "rejects a value that is not an image" do
      for value <- [nil, "image.png", :image, 1, %{}] do
        assert {:error,
                %Image.Error{reason: :invalid_argument, operation: :decode, value: ^value}} =
                 Image.QRCode.decode(value)
      end
    end
  end
end
