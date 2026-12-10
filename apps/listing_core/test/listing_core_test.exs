defmodule ListingCoreTest do
  use ExUnit.Case, async: true

  import ListingCore.Test.Fixture
  alias ListingCore.Test.Fixture

  # The contract of the software listing profile (decision
  # 2026-12-09-listing-core-profile, rules L1-L8). Each test changes one fact
  # of a truthful listing; the verdict is the first rule broken, or admission.

  defp admit(software \\ %{}, host_overrides \\ %{}, manifest \\ Fixture.manifest()),
    do: ListingCore.admit(listing(software), manifest, host(host_overrides))

  describe "admission" do
    test "a truthful extension listing is admitted with its verified facts" do
      assert {:ok, admitted} = admit()
      assert admitted.forms == ["extension"]
      assert admitted.stage == 6
      assert admitted.proof_bank == "not_proven"
      refute admitted.unreviewed
      refute admitted.modest
      assert admitted.listing["id"] == "https://acme.example/listings/school"
    end

    test "a standalone form bundles exactly the pinned components" do
      assert {:ok, %{forms: ["standalone"]}} =
               admit(%{"forms" => ["standalone"], "bundle" => components()})

      assert {:ok, %{forms: ["extension", "standalone"]}} =
               admit(%{"forms" => ["extension", "standalone"], "bundle" => components()})
    end

    test "claiming less than verified is admitted, and marked modest" do
      assert {:ok, %{stage: 4, modest: true}} =
               admit(%{"evidence" => %{"stage" => "I4", "proof_bank" => "not_proven"}})
    end

    test "a generated, unreviewed listing that says so is admitted (P2)" do
      assert {:ok, %{unreviewed: true, custody_receipt: r}} =
               admit(%{"custody_receipt" => receipt(), "unreviewed" => true}, %{
                 custody_receipt: receipt()
               })

      assert r == receipt()
    end

    test "a generated listing someone reviewed is admitted without the label" do
      assert {:ok, %{unreviewed: false}} =
               admit(%{"custody_receipt" => receipt()}, %{
                 custody_receipt: receipt(),
                 reviewed: true
               })
    end
  end

  describe "L1 commit" do
    test "a short or non-hex source commit is refused" do
      for commit <- ["abcdef1", String.duplicate("AB", 20), String.duplicate("g", 40)] do
        assert {:error, :commit} = admit(%{"release" => release(%{"source_commit" => commit})})
      end
    end

    test "a SHA-256 commit is full" do
      assert {:ok, _} =
               admit(%{"release" => release(%{"source_commit" => String.duplicate("0", 64)})})
    end

    test "is checked first" do
      assert {:error, :commit} =
               admit(%{"release" => release(%{"source_commit" => "abc", "id" => "other"})})
    end
  end

  describe "L2 identity and L3 lock (no substitution)" do
    test "a release naming another extension or version is refused" do
      assert {:error, :identity} = admit(%{"release" => release(%{"id" => "clinic"})})
      assert {:error, :identity} = admit(%{"release" => release(%{"version" => "0.2.0"})})
    end

    test "a manifest other than the one the lock fingerprints is refused" do
      changed = Fixture.manifest(["school.course.read", "school.lesson.private"])
      assert {:error, :fingerprint} = admit(%{}, %{}, changed)

      assert {:error, :fingerprint} =
               admit(%{"release" => release(%{"manifest_sha256" => fingerprint(changed)})})
    end

    test "an invalid manifest has no fingerprint" do
      assert {:error, :fingerprint} = admit(%{}, %{}, Map.delete(Fixture.manifest(), :health))
    end
  end

  describe "L4 forms" do
    test "an extension-only listing bundles nothing" do
      assert {:error, :bundle} = admit(%{"bundle" => components()})
    end

    test "a standalone form bundles all and only the pinned components" do
      for bundle <- [[], Enum.take(components(), 1)] do
        assert {:error, :bundle} = admit(%{"forms" => ["standalone"], "bundle" => bundle})

        assert {:error, :bundle} =
                 admit(%{"forms" => ["extension", "standalone"], "bundle" => bundle})
      end
    end
  end

  describe "L5 stage (no over-claim)" do
    test "a stage above the verified one is refused" do
      assert {:error, :overclaim} = admit(%{}, %{stage: 5})
      assert {:error, :overclaim} = admit(%{}, %{stage: 0})
    end

    test "the verified stage comes from the host, never from the listing" do
      software = %{"evidence" => %{"stage" => "I3", "proof_bank" => "not_proven"}}
      assert {:ok, %{stage: 3, modest: false}} = admit(software, %{stage: 3})
      assert {:error, :overclaim} = admit(software, %{stage: 2})
    end
  end

  describe "L6 status" do
    test "a Proof Bank status other than the host's is refused" do
      assert {:error, :status} =
               admit(%{"evidence" => %{"stage" => "I6", "proof_bank" => "proven"}})
    end
  end

  describe "L7 receipt" do
    test "a generated listing without its custody receipt is refused" do
      assert {:error, :receipt} = admit(%{}, %{custody_receipt: receipt()})
    end

    test "a receipt on a listing that was not generated, or another receipt, is refused" do
      assert {:error, :receipt} = admit(%{"custody_receipt" => receipt()})

      assert {:error, :receipt} =
               admit(%{"custody_receipt" => String.duplicate("ef", 32)}, %{
                 custody_receipt: receipt()
               })
    end
  end

  describe "L8 label" do
    test "a generated, unreviewed listing must say so" do
      assert {:error, :label} =
               admit(%{"custody_receipt" => receipt()}, %{custody_receipt: receipt()})
    end

    test "the label is refused where it is untrue" do
      assert {:error, :label} = admit(%{"unreviewed" => true})

      assert {:error, :label} =
               admit(%{"custody_receipt" => receipt(), "unreviewed" => true}, %{
                 custody_receipt: receipt(),
                 reviewed: true
               })
    end
  end

  describe "exact shape" do
    test "an unknown, missing or mistyped software field is refused" do
      base = listing()
      sw = base["software"]

      for bad <- [
            Map.put(sw, "extra", 1),
            Map.delete(sw, "bundle"),
            Map.put(sw, "profile", "bizkit.marketplace.software.v2"),
            Map.put(sw, "release", Map.put(sw["release"], "extra", 1)),
            Map.put(sw, "release", Map.put(sw["release"], "contract_version", 2)),
            Map.put(sw, "components", []),
            Map.put(sw, "components", Enum.reverse(components())),
            Map.put(sw, "components", [hd(components()), hd(components())]),
            Map.put(sw, "components", [%{"app" => "task_core"}]),
            Map.put(sw, "forms", []),
            Map.put(sw, "forms", ["standalone", "extension"]),
            Map.put(sw, "forms", ["plugin"]),
            Map.put(sw, "evidence", %{"stage" => "I7", "proof_bank" => "not_proven"}),
            Map.put(sw, "evidence", %{"stage" => 6, "proof_bank" => "not_proven"}),
            Map.put(sw, "custody_receipt", "short"),
            Map.put(sw, "unreviewed", "no"),
            :not_a_map
          ] do
        assert {:error, :shape} =
                 ListingCore.admit(Map.put(base, "software", bad), Fixture.manifest(), host()),
               "admitted #{inspect(bad)}"
      end
    end

    test "a listing without the software profile is refused" do
      assert {:error, :shape} =
               ListingCore.admit(Map.delete(listing(), "software"), Fixture.manifest(), host())
    end

    test "the base listing.v1 snapshot must hold for the verified seller" do
      assert {:error, :invalid_marketplace_metadata} =
               admit(%{}, %{seller: "https://other.example/actor"})

      assert {:error, :invalid_marketplace_metadata} =
               ListingCore.admit(Map.put(listing(), "extra", 1), Fixture.manifest(), host())
    end
  end
end
