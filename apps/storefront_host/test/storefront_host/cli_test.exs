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
end
