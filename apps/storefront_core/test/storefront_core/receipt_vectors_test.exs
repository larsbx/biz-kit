defmodule StorefrontCore.ReceiptVectorsTest do
  @moduledoc """
  W6 across implementations: the committed vectors are exactly what the
  generator produces, every verdict is the Elixir check's, and the browser
  verifier page is served and agrees on every case (checked by
  `test/js/verify.test.mjs` under Node).
  """
  use ExUnit.Case, async: true

  alias StorefrontCore.{Receipt, ReceiptVectors}

  test "the committed vectors are the generator's output" do
    assert File.read!(ReceiptVectors.path()) == ReceiptVectors.json()
  end

  test "each verdict is Receipt.verify/4's, and every reason occurs" do
    %{"cases" => cases} = ReceiptVectors.path() |> File.read!() |> Jason.decode!()

    for c <- cases do
      got =
        Receipt.verify(
          c["entitlement"],
          c["holder"],
          c["lock"],
          ReceiptVectors.decode_keys(c["keys"])
        )

      assert ReceiptVectors.verdict(got) == c["verdict"], c["name"]
    end

    assert cases |> Enum.map(& &1["verdict"]) |> MapSet.new() ==
             MapSet.new(~w(ok malformed forged tampered wrong_holder lock_mismatch))
  end

  test "the verifier page is a single file with no network access" do
    html = File.read!(Application.app_dir(:storefront_core, "priv/static/verify.html"))
    refute html =~ ~r/<(script|link|img|iframe)[^>]+(src|href)=/i
    refute html =~ ~r/\b(fetch|XMLHttpRequest|WebSocket|EventSource|sendBeacon)\b/
    assert html =~ ~s(<script id="verify-core">)
  end
end
