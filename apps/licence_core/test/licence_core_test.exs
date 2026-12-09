defmodule LicenceCoreTest do
  # Contract of licence_core (docs/architecture/2026-12-09-licence-core-verification.md):
  # one describe per rule R1-R9, each the rule the Quint model, the TLA+ model
  # and the Lean twin state for licence_core.verification.
  use ExUnit.Case, async: true

  alias LicenceCore.{Certificate, Home, RevocationList, Trust}
  alias LicenceCore.Test.Keys

  @vendor Keys.keypair()
  @rogue Keys.keypair()
  @trust Trust.new(%{"vendor-2026" => @vendor.public})
  @fields %{id: "c1", licensee: "acme", line: 1, issued_on: ~D[2026-12-09]}

  defp valid, do: Keys.certificate(@fields, "vendor-2026", @vendor)

  describe "R1 signer: a certificate needs a pinned key" do
    test "a certificate the vendor signed verifies" do
      assert :ok = LicenceCore.verify(valid(), "acme", 1, @trust)
    end

    test "a key id that is not pinned is forged" do
      cert = Keys.certificate(@fields, "rogue", @rogue)
      assert {:error, :forged} = LicenceCore.verify(cert, "acme", 1, @trust)
    end

    test "a pinned key id with another key's signature does not verify" do
      cert = Keys.certificate(@fields, "vendor-2026", @rogue)
      assert {:error, :tampered} = LicenceCore.verify(cert, "acme", 1, @trust)
    end

    test "no pinned keys trusts nothing" do
      assert {:error, :forged} = LicenceCore.verify(valid(), "acme", 1, Trust.new(%{}))
    end
  end

  describe "R2 intact: the signature binds every field" do
    for {field, value} <- [id: "c2", licensee: "beta", line: 2, issued_on: ~D[2027-01-01]] do
      test "altering #{field} invalidates it" do
        cert = Map.put(valid(), unquote(field), unquote(Macro.escape(value)))
        assert {:error, :tampered} = LicenceCore.verify(cert, cert.licensee, cert.line, @trust)
      end
    end

    test "altering the signature invalidates it" do
      <<b, rest::binary>> = valid().signature
      cert = %{valid() | signature: <<Bitwise.bxor(b, 1), rest::binary>>}
      assert {:error, :tampered} = LicenceCore.verify(cert, "acme", 1, @trust)
    end

    test "the payload is domain-separated and length-delimited" do
      a = Keys.certificate(%{@fields | id: "c1", licensee: "acme"}, "vendor-2026", @vendor)
      b = Keys.certificate(%{@fields | id: "c1a", licensee: "cme"}, "vendor-2026", @vendor)
      refute Certificate.payload(a) == Certificate.payload(b)
      assert "biz-kit.licence.v1" <> _ = Certificate.payload(a)
    end

    test "a value that is not a certificate is malformed, never valid" do
      for bad <- [
            nil,
            %{},
            %{valid() | line: 0},
            %{valid() | id: ""},
            %{valid() | signature: nil}
          ] do
        assert {:error, :malformed} = LicenceCore.verify(bad, "acme", 1, @trust)
      end
    end
  end

  describe "R3 holder: the certificate names the installing home" do
    test "another home's certificate is refused" do
      assert {:error, :wrong_holder} = LicenceCore.verify(valid(), "beta", 1, @trust)
    end
  end

  describe "R4 line: the certificate names the installed release line" do
    test "another line is refused" do
      assert {:error, :wrong_line} = LicenceCore.verify(valid(), "acme", 2, @trust)
    end
  end

  describe "R5 revoked: an accepted revocation refuses a new install" do
    test "a certificate on an accepted list is refused" do
      {:ok, trust} = Trust.accept(@trust, Keys.revocation_list(["c1"], "vendor-2026", @vendor))
      assert {:error, :revoked} = LicenceCore.verify(valid(), "acme", 1, trust)
    end

    test "a list naming other ids leaves the certificate valid" do
      {:ok, trust} = Trust.accept(@trust, Keys.revocation_list(["c9"], "vendor-2026", @vendor))
      assert :ok = LicenceCore.verify(valid(), "acme", 1, trust)
    end

    test "reasons are reported in the model's order: forged, tampered, holder, line, revoked" do
      {:ok, trust} = Trust.accept(@trust, Keys.revocation_list(["c1"], "vendor-2026", @vendor))
      assert {:error, :wrong_holder} = LicenceCore.verify(valid(), "beta", 2, trust)
      assert {:error, :wrong_line} = LicenceCore.verify(valid(), "acme", 2, trust)
    end
  end

  describe "R6 lists: only a list a pinned key signed counts" do
    test "a list signed by an unpinned key is refused and changes nothing" do
      assert {:error, :forged} =
               Trust.accept(@trust, Keys.revocation_list(["c1"], "rogue", @rogue))
    end

    test "a pinned key id with another key's signature is refused" do
      assert {:error, :tampered} =
               Trust.accept(@trust, Keys.revocation_list(["c1"], "vendor-2026", @rogue))
    end

    test "a list whose ids were altered after signing is refused" do
      list = %{Keys.revocation_list(["c9"], "vendor-2026", @vendor) | ids: ["c1"]}
      assert {:error, :tampered} = Trust.accept(@trust, list)
    end

    test "accepted lists accumulate; their order does not matter" do
      l1 = Keys.revocation_list(["c1"], "vendor-2026", @vendor)
      l2 = Keys.revocation_list(["c2"], "vendor-2026", @vendor)
      {:ok, a} = Trust.accept(@trust, l1)
      {:ok, a} = Trust.accept(a, l2)
      {:ok, b} = Trust.accept(@trust, l2)
      {:ok, b} = Trust.accept(b, l1)
      assert a == b
      assert Trust.revoked?(a, "c1") and Trust.revoked?(a, "c2")
    end

    test "the list payload is independent of id order and duplicates" do
      a = %RevocationList{
        ids: ["c2", "c1"],
        issued_on: ~D[2026-12-09],
        key_id: "k",
        signature: <<>>
      }

      b = %{a | ids: ["c1", "c2", "c1"]}
      assert RevocationList.payload(a) == RevocationList.payload(b)
    end
  end

  describe "R7 offline: installing needs no network or membership" do
    test "an install is decided the same online or offline, member or lapsed" do
      outcomes =
        for online <- [true, false], member <- [true, false], cert <- [valid(), forged()] do
          home = Home.new("acme", @trust) |> Home.set_online(online) |> Home.set_member(member)
          {online, member, cert.id, match?({:ok, _}, Home.install(home, cert, 1))}
        end

      for cert_id <- ["c1", "f1"] do
        assert outcomes
               |> Enum.filter(&(elem(&1, 2) == cert_id))
               |> Enum.map(&elem(&1, 3))
               |> Enum.uniq()
               |> length() == 1
      end
    end

    test "a refused install leaves the home as it was" do
      home = Home.new("acme", @trust)
      assert {:error, :forged, ^home} = Home.install(home, forged(), 1)
    end
  end

  describe "R8 no kill: nothing stops an installed home" do
    test "every sequence of revocation, rogue lists, lapse, rejoin and network changes keeps it installed" do
      {:ok, installed} = Home.install(Home.new("acme", @trust), valid(), 1)

      for events <- sequences(4) do
        home = Enum.reduce(events, installed, &event/2)
        assert Home.installed(home) == %{licence: "c1", line: 1}, inspect(events)
      end
    end
  end

  describe "R9 local: a command is admitted exactly when the home is installed" do
    test "an installed home admits commands, whatever membership, network and revocation" do
      {:ok, installed} = Home.install(Home.new("acme", @trust), valid(), 1)

      for events <- sequences(3) do
        assert Home.admit?(Enum.reduce(events, installed, &event/2)), inspect(events)
      end
    end

    test "a home with nothing installed admits none" do
      for events <- sequences(3) do
        refute Home.admit?(Enum.reduce(events, Home.new("acme", @trust), &event/2)),
               inspect(events)
      end
    end

    test "the witness: revoked to it, lapsed and offline, it is still served" do
      {:ok, home} = Home.install(Home.new("acme", @trust), valid(), 1)
      home = event(:revoke_c1, home) |> Home.set_member(false) |> Home.set_online(false)
      assert Trust.revoked?(home.trust, "c1")
      assert Home.admit?(home)
    end
  end

  defp forged, do: Keys.certificate(%{@fields | id: "f1"}, "rogue", @rogue)

  @events [:revoke_c1, :rogue_list, :lapse, :join, :offline, :online]

  defp sequences(0), do: [[]]
  defp sequences(n), do: [[] | for(e <- @events, rest <- sequences(n - 1), do: [e | rest])]

  defp event(:revoke_c1, home),
    do: list(home, Keys.revocation_list(["c1"], "vendor-2026", @vendor))

  defp event(:rogue_list, home), do: list(home, Keys.revocation_list(["c1"], "rogue", @rogue))
  defp event(:lapse, home), do: Home.set_member(home, false)
  defp event(:join, home), do: Home.set_member(home, true)
  defp event(:offline, home), do: Home.set_online(home, false)
  defp event(:online, home), do: Home.set_online(home, true)

  defp list(home, list) do
    case Home.receive_list(home, list) do
      {:ok, home} -> home
      {:error, _, home} -> home
    end
  end
end
