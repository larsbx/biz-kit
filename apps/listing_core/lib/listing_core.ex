defmodule ListingCore do
  @moduledoc """
  The software listing profile `bizkit.marketplace.software.v1` (ADR
  2026-12-09 owned software, rules S2, P1, P2; decision
  2026-12-09-listing-core-profile).

  A software listing is a `bizkit.marketplace.listing.v1` snapshot plus one
  `"software"` object. `admit/3` admits it exactly when it is truthful, and
  otherwise names the first rule it breaks:

    * L1 `:commit`      the release's source commit is a full Git SHA
    * L2 `:identity`    the release names the manifest's id and version
    * L3 `:fingerprint` the release's manifest fingerprint is the manifest's
    * L4 `:bundle`      a standalone form bundles exactly the pinned
                        components; an extension-only listing bundles none
    * L5 `:overclaim`   the claimed induction stage is at most the verified one
    * L6 `:status`      the claimed Proof Bank status is the host's
    * L7 `:receipt`     the custody receipt is the host's, present exactly
                        when the release was generated
    * L8 `:label`       labelled unreviewed exactly when generated and unreviewed

  A listing of the wrong shape is `{:error, :shape}`; a base snapshot that
  does not hold for the verified seller is `{:error,
  :invalid_marketplace_metadata}`. Everything the host verified (`host`:
  seller, stage 0..6, Proof Bank status, custody receipt, review) is an
  argument and never read from the listing. The model is
  `formal/quint/obligations/listing_core_profile.qnt`.
  """

  alias BizKit.Extension.ReleaseLock
  alias FederationCore.Marketplace

  @profile "bizkit.marketplace.software.v1"
  @software_keys ~w(profile release components forms bundle evidence custody_receipt unreviewed)
  @release_keys ~w(id version contract_version source_commit manifest_sha256)
  @forms [["extension"], ["standalone"], ["extension", "standalone"]]
  @stages Map.new(0..6, &{"I#{&1}", &1})

  @type host :: %{
          seller: String.t(),
          stage: 0..6,
          proof_bank: String.t(),
          custody_receipt: String.t() | nil,
          reviewed: boolean()
        }
  @type reason ::
          :shape
          | :invalid_marketplace_metadata
          | :commit
          | :identity
          | :fingerprint
          | :bundle
          | :overclaim
          | :status
          | :receipt
          | :label

  @spec admit(term(), map(), host()) :: {:ok, map()} | {:error, reason()}
  def admit(%{"software" => software} = document, manifest, host) do
    with :ok <- shape(software),
         {:ok, listing} <-
           Marketplace.validate_metadata(Map.delete(document, "software"), host.seller),
         :ok <- rules(software, manifest, host) do
      claimed = @stages[software["evidence"]["stage"]]

      {:ok,
       %{
         listing: listing,
         release: software["release"],
         components: software["components"],
         forms: software["forms"],
         stage: claimed,
         modest: claimed < host.stage,
         proof_bank: host.proof_bank,
         custody_receipt: host.custody_receipt,
         unreviewed: software["unreviewed"]
       }}
    end
  end

  def admit(_document, _manifest, _host), do: {:error, :shape}

  # L1-L8 in order: the first rule broken is the verdict.
  defp rules(software, manifest, host) do
    release = software["release"]
    generated = host.custody_receipt != nil

    [
      commit: full_commit?(release["source_commit"]),
      identity: release["id"] == manifest[:id] and release["version"] == manifest[:version],
      fingerprint: ReleaseLock.fingerprint(manifest) == {:ok, release["manifest_sha256"]},
      bundle: software["bundle"] == expected_bundle(software),
      overclaim: @stages[software["evidence"]["stage"]] <= host.stage,
      status: software["evidence"]["proof_bank"] == host.proof_bank,
      receipt: software["custody_receipt"] == host.custody_receipt,
      label: software["unreviewed"] == (generated and not host.reviewed)
    ]
    |> Enum.find_value(:ok, fn {rule, holds} -> if !holds, do: {:error, rule} end)
  end

  defp expected_bundle(%{"forms" => ["extension"]}), do: []
  defp expected_bundle(%{"components" => components}), do: components

  defp full_commit?(commit), do: Regex.match?(~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/, commit)

  # The exact shape, before any rule: keys, types and canonical order.
  defp shape(software) do
    if is_map(software) and keys?(software, @software_keys) and software["profile"] == @profile and
         release?(software["release"]) and pins?(software["components"], 1) and
         software["forms"] in @forms and pins?(software["bundle"], 0) and
         evidence?(software["evidence"]) and receipt?(software["custody_receipt"]) and
         is_boolean(software["unreviewed"]),
       do: :ok,
       else: {:error, :shape}
  end

  defp keys?(map, keys), do: Enum.sort(Map.keys(map)) == Enum.sort(keys)

  defp release?(%{} = r),
    do:
      keys?(r, @release_keys) and r["contract_version"] == 1 and
        Enum.all?(~w(id version source_commit manifest_sha256), &text?(r[&1]))

  defp release?(_), do: false

  # Pins are sorted by app, unique, each exactly %{"app", "version"}.
  defp pins?(pins, min) when is_list(pins) and length(pins) >= min do
    apps = Enum.map(pins, &pin_app/1)
    nil not in apps and apps == Enum.uniq(Enum.sort(apps))
  end

  defp pins?(_, _), do: false

  defp pin_app(%{"app" => app, "version" => version} = pin) when map_size(pin) == 2,
    do: if(text?(app) and text?(version), do: app)

  defp pin_app(_), do: nil

  defp evidence?(%{} = e),
    do:
      keys?(e, ~w(stage proof_bank)) and Map.has_key?(@stages, e["stage"]) and
        text?(e["proof_bank"])

  defp evidence?(_), do: false

  defp receipt?(nil), do: true
  defp receipt?(r), do: is_binary(r) and Regex.match?(~r/\A[0-9a-f]{64}\z/, r)

  defp text?(v), do: is_binary(v) and byte_size(v) in 1..256 and String.valid?(v)
end
