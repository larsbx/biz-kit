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
    edit_json!(dir, "install.json", &Map.put(&1, "paid_through", "2020-01-01"))
    assert {:ok, %{licence: :ok}} = Install.install(dir)
    assert {:ok, %{runs: true}} = Install.run(dir)
  end
end
