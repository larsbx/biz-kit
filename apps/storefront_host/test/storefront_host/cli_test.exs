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

  describe "vendor custody, rotate and peer trust" do
    test "a vendor key made outside the repository signs certificates and lists its trust checks",
         %{tmp_dir: dir} do
      vendor = Path.join(dir, "vendor")
      key = Path.join(vendor, "v1.key")
      trust = Path.join(vendor, "trust.json")
      cert = Path.join(dir, "member.json")
      list = Path.join(dir, "revocations.json")
      buyer = Path.join(dir, "buyer")
      fp = String.duplicate("ab", 32)

      assert {:ok, ["ok: vendor key v1 in " <> _]} = CLI.run(["vendor", "keygen", vendor, "v1"])
      assert {:error, "refused: :exists"} = CLI.run(["vendor", "keygen", vendor, "v1"])

      assert {:ok, ["ok: certificate for https://alpha.example/actor" <> _]} =
               CLI.run([
                 "vendor",
                 "certify",
                 key,
                 "https://alpha.example/actor",
                 fp,
                 "2027-12-31",
                 cert
               ])

      {:ok, keys} = StorefrontHost.Vendor.trust(trust)

      assert {:ok, %{fingerprint: ^fp}} =
               cert |> File.read!() |> Jason.decode!() |> StorefrontHost.MemberCert.verify(keys)

      assert {:ok, [_]} =
               CLI.run([
                 "vendor",
                 "revoke",
                 "--key",
                 key,
                 list,
                 "1",
                 "https://beta.example/actor",
                 "2026-12-30"
               ])

      assert {:ok, %{seq: 1}} =
               list |> File.read!() |> Jason.decode!() |> StorefrontHost.Revocations.verify(keys)

      # A buyer bootstrapped from the demo trust refuses it; given the vendor's trust, learns it.
      assert {:ok, ["ok"]} = CLI.run(["peer", "init", buyer, "Buyer Home"])
      assert {:error, "refused: :forged"} = CLI.run(["peer", "learn", buyer, list])
      assert {:ok, ["ok"]} = CLI.run(["peer", "trust", buyer, trust])
      assert {:ok, ["ok"]} = CLI.run(["peer", "learn", buyer, list])

      assert {:error, "usage: vendor certify" <> _} =
               CLI.run(["vendor", "certify", key, "a", fp, "someday", cert])

      assert {:error, "refused: :malformed"} =
               CLI.run(["vendor", "certify", trust, "a", fp, "2027-12-31", cert])
    end

    test "vendor epochs survive a vendor key change", %{tmp_dir: dir} do
      alias StorefrontHost.{Feed, MemberCert, Vendor}

      {:ok, first} = Vendor.keygen(dir, "issuer-1")
      out = Path.join(dir, "member.json")
      fp = fn k -> Feed.fingerprint(k) end

      issue = fn key, epoch, id, public ->
        CLI.run([
          "vendor",
          "certify",
          key,
          "actor",
          fp.(public),
          "2028-01-01",
          out,
          "--seller-key-id",
          id,
          "--epoch",
          to_string(epoch)
        ])
      end

      assert {:error, _} = issue.(first.key, 2, "b", "B")
      assert {:ok, _} = issue.(first.key, 1, "a", "A")
      assert {:ok, _} = issue.(first.key, 1, "a", "A")
      assert {:error, _} = issue.(first.key, 1, "a", "B")
      assert {:error, _} = issue.(first.key, 3, "c", "C")
      assert {:error, _} = issue.(first.key, 2, "a", "B")
      assert {:error, _} = issue.(first.key, 2, "b", "A")
      {:ok, second} = Vendor.keygen(dir, "issuer-2")
      assert {:ok, _} = issue.(second.key, 2, "b", "B")
      assert {:error, _} = issue.(first.key, 1, "a", "A")
      {:ok, trust} = Vendor.trust(second.trust)
      doc = Jason.decode!(File.read!(out))
      assert {:ok, v} = MemberCert.verify(doc, Map.take(trust, ["issuer-2"]))
      assert v.history == [[1, "a", fp.("A")], [2, "b", fp.("B")]]
      [journal] = Path.wildcard(Path.join(dir, "rotation-*.json"))
      File.write!(journal, "{}")
      assert {:error, _} = issue.(second.key, 3, "c", "C")
    end

    test "buyer init and competing writers cannot reset local history", %{tmp_dir: dir} do
      assert {:ok, _} = CLI.run(["peer", "init", dir, "buyer"])
      assert {:error, "refused: :exists"} = CLI.run(["peer", "init", dir, "other"])
      File.mkdir!(Path.join(dir, "peers.lock"))
      assert {:error, "refused: :busy"} = CLI.run(["peer", "sync", dir])
    end

    test "rotate replaces a stopped home's key and keeps the old one listed", %{tmp_dir: dir} do
      {:ok, %{pair: first}} =
        StorefrontHost.Durable.open(
          dir,
          &StorefrontHost.Demo.published(&1, "https://a.example/actor", "bakery")
        )

      assert {:ok, ["ok: key " <> line]} = CLI.run(["rotate", dir])
      [id, fingerprint] = String.split(line, " fingerprint ")

      {:ok, %{pair: second, store: store}} =
        StorefrontHost.Durable.open(dir, fn _ -> flunk("reseeded") end)

      assert second.id == id
      assert StorefrontHost.Feed.fingerprint(second.public) == fingerprint
      assert StorefrontCore.keys(store)["demo-1"] == first.public
      assert {:error, "refused: :enoent"} = CLI.run(["rotate", Path.join(dir, "none")])
    end
  end
end
