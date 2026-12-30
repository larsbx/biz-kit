defmodule StorefrontHost.CLITest do
  # The `local` command the `home` release runs for C1 on the virtual
  # network (gate N2), the same as `mix storefront.local`. `verify` is
  # tested beside `mix storefront.verify` (StorefrontHostTest).
  use ExUnit.Case, async: true

  alias StorefrontHost.CLI

  @moduletag :tmp_dir

  describe "local" do
    test "writes demo files, runs the suite and a grant, and refuses by reason", %{tmp_dir: dir} do
      assert {:ok, ["ok"]} = CLI.run(["local", "demo-files", dir])
      assert {:ok, [_]} = CLI.run(["local", "install", dir])
      assert {:ok, ["digest " <> digest]} = CLI.run(["local", "suite", dir])
      assert digest =~ ~r/^[0-9a-f]{64}$/

      assert {:ok, ["ok: " <> _]} =
               CLI.run(["local", "grant", dir, "Bea Books", "ledger", "2026-12-31", "2026-12-17"])

      assert {:error, "refused: :not_member"} =
               CLI.run(["local", "relay", dir, "Bea Books", "ledger", "2026-12-18"])

      assert {:error, "usage: " <> _} = CLI.run(["local", "nonsense", dir])
    end
  end

  describe "vendor revoke and peer learn" do
    test "a signed list written by the demo vendor is learned once", %{tmp_dir: dir} do
      out = Path.join(dir, "revocations.json")
      buyer = Path.join(dir, "buyer")

      assert {:ok, ["ok: revocation list 2 with 1 entries"]} =
               CLI.run(["vendor", "revoke", out, "2", "https://beta.example/actor", "2026-12-30"])

      assert {:ok, %{seq: 2}} =
               out
               |> File.read!()
               |> Jason.decode!()
               |> StorefrontHost.Revocations.verify(StorefrontHost.Demo.trust())

      assert {:ok, ["ok"]} = CLI.run(["peer", "init", buyer, "Buyer Home"])
      assert {:ok, ["ok"]} = CLI.run(["peer", "learn", buyer, out])
      assert {:error, "refused: :stale"} = CLI.run(["peer", "learn", buyer, out])

      for bad <- [["0"], ["x"], ["2", "https://beta.example/actor"], ["2", "a", "someday"]] do
        assert {:error, "usage: vendor revoke" <> _} = CLI.run(["vendor", "revoke", out | bad])
      end
    end
  end
end
