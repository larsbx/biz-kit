defmodule ProofBankCore.Activations do
  @moduledoc """
  Governance's signed decision on which release of which extension runs for a tenant, as a
  domain on the ledger (docs/architecture/2026-12-23-extension-activation.md, rules X1-X6).

    * `ExtensionEnabledV1` names a release: an extension id, its version, the digest of the
      specification it implements and the extensions it requires. The specification must be
      approved for that tenant (`ProofBankCore.Approvals`) when the decision is admitted.
      Enabling another release of an enabled extension replaces it: an upgrade or a
      rollback is one event.
    * `ExtensionDisabledV1` turns the extension off, unless an enabled one requires it.

  It is the switch of the domain port, in the slot `:extensions`: `enabled?/3` tells the
  append gate whether the release that is running is the one governance enabled. It starts
  nothing and grants nobody anything.
  """

  alias ProofBankCore.Approvals

  @enabled "ExtensionEnabledV1"
  @disabled "ExtensionDisabledV1"

  @id ~r/\A[a-z][a-z0-9_]{0,63}\z/
  @version ~r/\A(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}\z/

  @type release :: %{
          id: String.t(),
          version: String.t(),
          specification: Approvals.digest(),
          requires: [String.t()]
        }
  @type record :: %{
          status: :ENABLED | :DISABLED,
          version: pos_integer(),
          release: release()
        }
  @type state :: %{{chapter :: String.t(), tenant :: String.t()} => %{String.t() => record()}}
  @type command :: {type :: String.t(), payload :: map()}

  # -- the domain port ----------------------------------------------------------------

  def event_types do
    common = %{"tenant_id" => :string, "extension_id" => :string, "expected_version" => :int}

    %{
      @enabled =>
        spec(
          Map.merge(common, %{
            "release" => :string,
            "specification" => :string,
            "requires" => :any
          })
        ),
      @disabled => spec(common)
    }
  end

  defp spec(required),
    do: %{
      required_roles: ["governance"],
      disclosure_class: :own_data,
      stream: {:payload_field, "extensions", "tenant_id"},
      payload: %{required: required, optional: %{}}
    }

  def init, do: %{}

  @doc "Enabling asks whether the specification is approved."
  def reads, do: [:specifications]

  @doc "`:ok` when the event may be appended to a gate holding the slots of `view`."
  def check(env, view) do
    with :ok <- governance(env, view.role_keys),
         :ok <- approved(env, view),
         {:ok, _} <- admit(env, view.extensions),
         do: :ok
  end

  @doc "The activations after an admitted event."
  def fold(env, view) do
    {:ok, state} = admit(env, view.extensions)
    state
  end

  @doc "Whether `release` is the one enabled for the tenant that `env` names."
  @spec enabled?(state(), map(), release()) :: boolean()
  def enabled?(state, %{chapter_id: chapter, payload: payload}, release),
    do:
      match?(
        %{status: :ENABLED, release: ^release},
        all(state, chapter, payload["tenant_id"])[release.id]
      )

  defp governance(%{chapter_id: chapter, signers: [signer]}, role_keys) do
    if Map.get(role_keys[{chapter, "governance"}] || %{}, signer.key_id) == signer.pubkey,
      do: :ok,
      else: {:error, :extension_governance_not_declared}
  end

  defp governance(_, _), do: {:error, :extension_governance_not_declared}

  # Asked when enabling, not on replay: revoking the text later rewrites no history.
  defp approved(%{type: @enabled, chapter_id: chapter, payload: p}, view) do
    with :ok <- well_formed(release(p)),
         {:ok, _} <-
           Approvals.approved(view.specifications, chapter, p["tenant_id"], p["specification"]),
         do: :ok
  end

  defp approved(_, _), do: :ok

  defp well_formed(%{id: id, version: version, requires: requires}) do
    if id?(id) and version =~ @version and is_list(requires) and Enum.all?(requires, &id?/1) and
         requires == requires |> Enum.uniq() |> Enum.sort(),
       do: :ok,
       else: {:error, :malformed_release}
  end

  defp id?(id), do: is_binary(id) and id =~ @id

  defp admit(%{type: type, chapter_id: chapter, payload: p}, state) do
    all = all(state, chapter, p["tenant_id"])
    record = all[p["extension_id"]]

    with :ok <- seen(record, p["expected_version"]),
         {:ok, status, release} <- decide(type, p, record, all) do
      record = %{status: status, version: p["expected_version"] + 1, release: release}
      all = Map.put(all, release.id, record)
      {:ok, Map.put(state, {chapter, p["tenant_id"]}, all)}
    end
  end

  defp seen(record, version),
    do: if(version(record) == version, do: :ok, else: {:error, :stale_version})

  defp decide(@enabled, p, record, all) do
    release = release(p)

    cond do
      match?(%{status: :ENABLED, release: ^release}, record) ->
        {:error, :extension_already_enabled}

      missing = Enum.find(release.requires, &(not on?(all[&1]))) ->
        {:error, {:requires_extension, missing}}

      # Two that require each other could never be turned off again.
      release.id in required(release.requires, all) ->
        {:error, :extension_requires_itself}

      true ->
        {:ok, :ENABLED, release}
    end
  end

  defp decide(@disabled, %{"extension_id" => id}, record, all) do
    dependent =
      Enum.find_value(Enum.sort(all), fn {other, r} ->
        if on?(r) and id in r.release.requires, do: other
      end)

    cond do
      not on?(record) -> {:error, :extension_not_enabled}
      dependent -> {:error, {:required_by, dependent}}
      true -> {:ok, :DISABLED, record.release}
    end
  end

  # Everything `ids` require, themselves included. What is enabled holds no cycle.
  defp required(ids, all),
    do: Enum.flat_map(ids, &[&1 | required(all[&1].release.requires, all)])

  defp on?(record), do: match?(%{status: :ENABLED}, record)

  # -- what a person signs --------------------------------------------------------------

  @doc "The command that takes `action` on `release`, or why there is nothing to sign."
  @spec command(state(), String.t(), String.t(), release(), String.t()) ::
          {:ok, command()} | {:error, term()}
  def command(state, chapter, tenant, release, action) do
    all = all(state, chapter, tenant)
    version = version(all[release.id])

    with {:ok, {type, payload}} <- signable(action, tenant, release, version),
         {:ok, _status, _release} <- decide(type, payload, all[release.id], all),
         do: {:ok, {type, payload}}
  end

  defp signable("enable", tenant, release, version), do: {:ok, enable(tenant, release, version)}

  defp signable("disable", tenant, release, version),
    do: {:ok, disable(tenant, release.id, version)}

  defp signable(_, _, _, _), do: {:error, :unknown_extension_action}

  @doc "The command that enables `release`, seen at `version` (0 when never decided on)."
  @spec enable(String.t(), release(), non_neg_integer()) :: command()
  def enable(tenant, release, version) do
    {@enabled,
     %{
       "tenant_id" => tenant,
       "extension_id" => release.id,
       "release" => release.version,
       "specification" => release.specification,
       "requires" => release.requires,
       "expected_version" => version
     }}
  end

  @doc "The command that disables an extension, seen at `version`."
  @spec disable(String.t(), String.t(), non_neg_integer()) :: command()
  def disable(tenant, id, version) do
    {@disabled, %{"tenant_id" => tenant, "extension_id" => id, "expected_version" => version}}
  end

  defp release(p),
    do: %{
      id: p["extension_id"],
      version: p["release"],
      specification: p["specification"],
      requires: p["requires"]
    }

  # -- what the ledger says ------------------------------------------------------------

  @doc "The decisions for a tenant, by extension id."
  @spec all(state(), String.t(), String.t()) :: %{String.t() => record()}
  def all(state, chapter, tenant), do: Map.get(state, {chapter, tenant}, %{})

  defp version(nil), do: 0
  defp version(record), do: record.version
end
