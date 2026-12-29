defmodule StorefrontHost.InstallTest do
  @moduledoc """
  The installer a packaged home release runs (phase C0 of ADR 2026-12-09):
  it verifies the licence and the bought entitlement from files alone,
  installs, writes the home to its own directory, and restores it on the
  next run. Nothing here reads a network, a clock or a membership service.
  """
  use ExUnit.Case, async: true

  alias StorefrontHost.{Demo, Install}

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    :ok = Demo.install_files(dir)
    %{dir: dir}
  end

  defp edit_json!(dir, file, fun),
    do:
      File.write!(
        Path.join(dir, file),
        dir |> Path.join(file) |> File.read!() |> Jason.decode!() |> fun.() |> Jason.encode!()
      )

  test "a licence document round-trips through its JSON codec", %{dir: dir} do
    doc = dir |> Path.join("licence.json") |> File.read!() |> Jason.decode!()
    assert {:ok, certificate} = Install.licence(doc)
    assert Install.licence_document(certificate) == doc
  end

  test "install verifies the licence and the entitlement, installs and saves the home",
       %{dir: dir} do
    assert {:ok, %{licence: :ok, installed: [release]}} = Install.install(dir)
    assert release == {Demo.seller(), Demo.release()}
    assert File.regular?(Path.join(dir, "home.state"))
  end

  test "run restores the saved home: the release runs and the ledger keeps its entries",
       %{dir: dir} do
    {:ok, _} = Install.install(dir)
    assert {:ok, %{runs: true, guidance_entries: 2}} = Install.run(dir)
    assert {:ok, %{runs: true, guidance_entries: 4}} = Install.run(dir)
  end

  test "a tampered licence is refused and nothing is installed", %{dir: dir} do
    edit_json!(dir, "licence.json", &Map.put(&1, "line", 2))
    assert {:error, {:licence, :tampered}} = Install.install(dir)
    refute File.exists?(Path.join(dir, "home.state"))
  end

  test "a licence for another home is refused", %{dir: dir} do
    edit_json!(dir, "install.json", &Map.put(&1, "home", "Mallory"))
    assert {:error, {:licence, :wrong_holder}} = Install.install(dir)
  end

  test "a licence signed by an untrusted key is refused", %{dir: dir} do
    edit_json!(dir, "trust.json", fn keys ->
      Map.new(keys, fn {k, _} -> {k, Base.encode64(:crypto.strong_rand_bytes(32))} end)
    end)

    assert {:error, {:licence, :tampered}} = Install.install(dir)
  end

  test "an entitlement for another lock is refused", %{dir: dir} do
    edit_json!(dir, "install.json", &Map.put(&1, "lock", "sha256:" <> String.duplicate("0", 64)))
    assert {:error, {:install, :lock_mismatch}} = Install.install(dir)
    refute File.exists?(Path.join(dir, "home.state"))
  end

  test "run before install says so", %{dir: dir} do
    assert {:error, :not_installed} = Install.run(dir)
  end

  test "the home installs whatever its membership: a lapsed one is enough", %{dir: dir} do
    Demo.member_file(dir, ~D[2020-01-01])
    assert {:ok, %{licence: :ok}} = Install.install(dir)
    assert {:ok, %{runs: true}} = Install.run(dir)
  end

  describe "membership comes only from the cooperative's certificate" do
    defp relay(dir) do
      {:ok, _} = Install.install(dir)

      {:ok, :ok} =
        Install.command(["grant", dir, "Bea Books", "ledger", "2026-12-31", "2026-12-17"])

      Install.command(["relay", dir, "Bea Books", "ledger", "2026-12-18"])
    end

    test "a member's certificate opens the relay read", %{dir: dir} do
      Demo.member_file(dir, ~D[2099-01-01])
      assert {:ok, _} = relay(dir)
    end

    test "no certificate, a forged one, or one for another business: lapsed", %{dir: dir} do
      assert relay(dir) == {:error, :not_member}

      Demo.member_file(dir, ~D[2099-01-01])
      edit_json!(dir, "member.json", &Map.put(&1, "paid_through", "2199-01-01"))
      assert relay(dir) == {:error, :not_member}

      Demo.member_file(dir, ~D[2099-01-01])

      File.write!(
        Path.join(dir, "cooperative.json"),
        Jason.encode!(%{"biz-kit-demo-cooperative" => Base.encode64(Demo.keypair().public)})
      )

      assert relay(dir) == {:error, :not_member}
    end

    test "malformed optional membership files install, lapsed (M1)", %{dir: dir} do
      Demo.member_file(dir, ~D[2099-01-01])

      for cooperative <- [%{"coop" => nil}, %{"coop" => 7}, %{"coop" => "not base64!"}, ["coop"]] do
        File.write!(Path.join(dir, "cooperative.json"), Jason.encode!(cooperative))
        assert relay(dir) == {:error, :not_member}
      end
    end

    test "a certificate naming another business is not this home's", %{dir: dir} do
      edit_json!(dir, "install.json", &Map.put(&1, "home", "Other Shop"))
      Demo.member_file(dir, ~D[2099-01-01])
      edit_json!(dir, "install.json", &Map.put(&1, "home", "Demo Home"))
      assert relay(dir) == {:error, :not_member}
    end
  end

  describe "C1 across processes: each call restores and saves the home in its directory" do
    defp member!(dir), do: Demo.member_file(dir, ~D[2099-01-01])

    defp copy!(dir, name) do
      copy = Path.join(dir, name)
      File.mkdir_p!(copy)

      for f <-
            ~w(licence.json trust.json entitlement.json keys.json install.json cooperative.json),
          do: File.cp!(Path.join(dir, f), Path.join(copy, f))

      copy
    end

    test "the local suite gives a lapsed and a member install the same digest", %{dir: dir} do
      member = copy!(dir, "member")
      member!(member)

      assert {:ok, %{digest: digest, results: results}} = Install.suite(dir)
      assert {:ok, %{digest: ^digest, results: ^results}} = Install.suite(member)

      # The suite exercises real outcomes, not one constant answer.
      assert [:ok, {:error, :wrong_line}, {:error, :tampered} | _] = results
      assert {:ok, true} in results and {:ok, false} in results
    end

    test "the digest tells apart homes whose local data differ", %{dir: dir} do
      other = copy!(dir, "other")
      edit_json!(other, "install.json", &Map.put(&1, "lock", String.duplicate("0", 64)))
      {:ok, %{digest: a}} = Install.suite(dir)
      {:ok, %{digest: b}} = Install.suite(other)
      refute a == b
    end

    test "an advisor grant is issued, used and revoked, one call at a time", %{dir: dir} do
      member!(dir)
      {:ok, _} = Install.install(dir)
      cmd = &Install.command([&1, dir | &2])

      assert cmd.("relay", ["Bea Books", "ledger", "2026-12-17"]) == {:error, :no_grant}
      assert cmd.("grant", ["Bea Books", "ledger", "2026-12-31", "2026-12-17"]) == {:ok, :ok}
      assert {:ok, _} = cmd.("relay", ["Bea Books", "ledger", "2026-12-18"])
      assert {:ok, _} = cmd.("read", ["Bea Books", "ledger", "2026-12-18"])
      assert cmd.("read", ["Bea Books", "payroll", "2026-12-18"]) == {:error, :scope}
      assert cmd.("revoke", ["Bea Books", "2026-12-19"]) == {:ok, :ok}
      assert cmd.("relay", ["Bea Books", "ledger", "2026-12-19"]) == {:error, :no_grant}
      assert cmd.("read", ["Bea Books", "ledger", "2026-12-19"]) == {:error, :no_grant}

      assert {:ok, entries} = cmd.("export", ["2026-12-20"])

      assert Enum.map(entries, &{&1.kind, &1.ok}) == [
               {:read, false},
               {:grant, true},
               {:read, true},
               {:read, true},
               {:read, false},
               {:revoke, true},
               {:read, false},
               {:read, false}
             ]
    end

    test "a lapsed home grants, reads and revokes on site; only the relay is refused",
         %{dir: dir} do
      {:ok, _} = Install.install(dir)
      cmd = &Install.command([&1, dir | &2])

      assert cmd.("grant", ["Bea Books", "ledger", "2026-12-31", "2026-12-17"]) == {:ok, :ok}
      assert {:ok, _} = cmd.("read", ["Bea Books", "ledger", "2026-12-18"])
      assert cmd.("relay", ["Bea Books", "ledger", "2026-12-18"]) == {:error, :not_member}
      assert cmd.("revoke", ["Bea Books", "2026-12-19"]) == {:ok, :ok}
    end

    test "a command before install, or malformed, is refused", %{dir: dir} do
      assert Install.command(["grant", dir, "Bea Books", "ledger", "2026-12-31", "2026-12-17"]) ==
               {:error, :not_installed}

      {:ok, _} = Install.install(dir)

      assert Install.command(["grant", dir, "Bea Books", "ledger", "soon", "2026-12-17"]) ==
               {:error, :usage}

      assert Install.command(["teleport", dir]) == {:error, :usage}
    end
  end
end
