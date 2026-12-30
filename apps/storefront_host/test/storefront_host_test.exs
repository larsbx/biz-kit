defmodule StorefrontHostTest do
  @moduledoc """
  The local storefront demo end to end: a seeded shop served over real HTTP,
  a purchase by a browser-only buyer, and the bought entitlement verified
  offline from files alone.
  """
  use ExUnit.Case, async: false

  alias StorefrontHost.{Demo, Server, Verify}

  setup do
    server = start_supervised!({Server, port: 0})
    %{base: "http://127.0.0.1:#{Server.port(server)}"}
  end

  test "the demo signer signs only Biz-kit's own signing domain" do
    pair = Demo.keypair()
    sign = Demo.signer(pair)
    payload = "biz-kit.entitlement.v1|demo"
    assert :crypto.verify(:eddsa, :none, payload, sign.(payload), [pair.public, :ed25519])
    assert_raise FunctionClauseError, fn -> sign.("hawala|demo") end
  end

  test "the seeded shop shows exactly its one truthful listing, with the fee" do
    [page] = StorefrontCore.catalogue(Demo.store(Demo.keypair()))
    assert page.release == Demo.release()
    assert {page.quote.total, page.quote.fee, page.quote.currency} == {10_329, 329, "USD"}
  end

  test "a buyer with only a browser buys and verifies the entitlement offline", %{base: base} do
    assert {200, home} = get(base <> "/")
    assert home =~ "School" and home =~ "103.29 USD"
    [_, lock] = Regex.run(~r/lock ([0-9a-f]{64})/, home)

    assert {200, order} = post(base <> "/checkout", release: Demo.release(), holder: "Ada Shop")
    [_, id, token] = Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order)

    assert {200, doc} = post(base <> "/orders/#{id}/entitlement", token: token)
    assert {200, keys} = get(base <> "/keys.json")

    assert Verify.verify(doc, keys, "Ada Shop", lock) == :ok
    assert {:error, _} = Verify.verify(doc, keys, "Someone Else", lock)

    assert {:error, _} =
             Verify.verify(String.replace(doc, "Ada Shop", "Eve Shop"), keys, "Eve Shop", lock)
  end

  test "the entitlement needs the order's token", %{base: base} do
    {200, order} = post(base <> "/checkout", release: Demo.release(), holder: "Ada Shop")
    [_, id, _token] = Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order)
    assert {403, _} = post(base <> "/orders/#{id}/entitlement", token: "guess")
  end

  @tag :tmp_dir
  test "mix storefront.verify passes a genuine entitlement and names why it fails another",
       %{base: base, tmp_dir: dir} do
    {200, home} = get(base <> "/")
    [_, lock] = Regex.run(~r/lock ([0-9a-f]{64})/, home)
    {200, order} = post(base <> "/checkout", release: Demo.release(), holder: "Ada Shop")
    [_, id, token] = Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order)
    {200, doc} = post(base <> "/orders/#{id}/entitlement", token: token)
    {200, keys} = get(base <> "/keys.json")
    File.write!(e = Path.join(dir, "entitlement.json"), doc)
    File.write!(k = Path.join(dir, "keys.json"), keys)

    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    Mix.Tasks.Storefront.Verify.run([e, k, "--holder", "Ada Shop", "--lock", lock])
    assert_received {:mix_shell, :info, ["ok: a genuine entitlement of Ada Shop to " <> ^lock]}

    assert_raise Mix.Error, ~r/not verified/, fn ->
      Mix.Tasks.Storefront.Verify.run([e, k, "--holder", "Eve", "--lock", lock])
    end

    assert_raise Mix.Error, ~r/usage/, fn -> Mix.Tasks.Storefront.Verify.run([e]) end
  end

  @tag :tmp_dir
  test "the release's verify command gives the same verdicts", %{base: base, tmp_dir: dir} do
    {200, home} = get(base <> "/")
    [_, lock] = Regex.run(~r/lock ([0-9a-f]{64})/, home)
    {200, order} = post(base <> "/checkout", release: Demo.release(), holder: "Ada Shop")
    [_, id, token] = Regex.run(~r/data-order="([^"]+)" data-token="([^"]+)"/, order)
    {200, doc} = post(base <> "/orders/#{id}/entitlement", token: token)
    {200, keys} = get(base <> "/keys.json")
    File.write!(e = Path.join(dir, "entitlement.json"), doc)
    File.write!(k = Path.join(dir, "keys.json"), keys)
    verify = &StorefrontHost.CLI.run(["verify", e, k, "--holder", &1, "--lock", lock])

    assert {:ok, ["ok: a genuine entitlement of Ada Shop to " <> ^lock]} = verify.("Ada Shop")
    assert {:error, "not verified: " <> _} = verify.("Eve")
    assert {:error, "usage: " <> _} = StorefrontHost.CLI.run(["verify", e, k])
  end

  test "verification reads only what it is given: no keys, no pass" do
    assert {:error, :malformed} = Verify.verify("{}", "{}", "Ada Shop", "lock")
    assert {:error, :malformed} = Verify.verify("not json", "{}", "Ada Shop", "lock")
  end

  defp get(url), do: request(:get, {String.to_charlist(url), []})

  defp post(url, form),
    do:
      request(
        :post,
        {String.to_charlist(url), [], ~c"application/x-www-form-urlencoded",
         URI.encode_query(form)}
      )

  defp request(method, req) do
    {:ok, {{_, status, _}, _headers, body}} =
      :httpc.request(method, req, [autoredirect: false], body_format: :binary)

    {status, body}
  end
end
