defmodule ProofBankCore.DomainSpec.Machine do
  @moduledoc """
  A parsed `ProofBankCore.DomainSpec`, run: `Spec.domain` of
  formal/lean/BizKitDomainSpecV1.lean, transcribed by hand and compared with it on
  committed histories (formal/link/lean/DomainSpecV1Agreement.lean).

  It is a reference to compare an implementation with, not a ledger: it verifies no
  signature, and its host says which roles a signer has.
  """

  alias ProofBankCore.DomainSpec

  @type actor :: %{roles: [String.t()], key_id: binary(), pubkey: binary()}
  @type request :: %{
          actor: actor(),
          resource: String.t(),
          action: String.t(),
          fields: %{String.t() => binary()},
          version: nil | non_neg_integer()
        }
  @typedoc "Each resource's records, by the values of their key."
  @type state :: %{String.t() => %{[binary()] => map()}}

  @spec init(DomainSpec.t()) :: state()
  def init(spec), do: Map.new(spec["resources"], &{&1["name"], %{}})

  @doc """
  The state after an admitted request, or why it is refused. The specification says
  only *whether* a request is refused; the reason is for people.
  """
  @spec step(DomainSpec.t(), state(), request()) :: {:ok, state()} | {:error, term()}
  def step(spec, state, request) do
    resource = DomainSpec.resource(spec, request.resource)

    with %{} = action <- DomainSpec.action(resource, request.action) || {:error, :unknown_action},
         kind = DomainSpec.step(action),
         :ok <- valid(kind, resource, request),
         :ok <- allowed(action, spec, state, request),
         rows = state[resource["name"]],
         key = key(resource, request.fields),
         {:ok, record} <- result(kind, rows[key], request),
         :ok <- fits(resource, Map.delete(rows, key), record) do
      {:ok, put_in(state, [resource["name"], key], record)}
    end
  end

  @doc "The request a tool makes for `actor`, or nil. It has its action's authority and no more."
  def call(spec, actor, tool, fields, version \\ nil) do
    with %{} = t <- Enum.find(spec["tools"], &(&1["name"] == tool)) do
      %{
        actor: actor,
        resource: t["resource"],
        action: t["action"],
        fields: fields,
        version: version
      }
    end
  end

  def key(resource, fields), do: Enum.map(resource["key"], &fields[&1])

  defp valid({:create, _, _}, r, %{version: nil, fields: fields}),
    do: exactly(fields, r["key"] ++ r["required"], r["optional"])

  defp valid({:move, _, _}, r, %{version: v, fields: fields}) when is_integer(v) and v >= 0,
    do: exactly(fields, r["key"], [])

  defp valid(_, _, _), do: {:error, :invalid_input}

  defp exactly(fields, must, may) do
    names = Map.keys(fields)

    if must -- names == [] and names -- (must ++ may) == [] and
         Enum.all?(Map.values(fields), &is_binary/1),
       do: :ok,
       else: {:error, :invalid_input}
  end

  defp allowed(action, spec, state, %{actor: actor, fields: fields}) do
    if Enum.any?(action["by"], &by?(&1, spec, state, actor, fields)),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp by?(%{"role" => role}, _, _, actor, _), do: role in actor.roles

  defp by?(%{"holder" => name, "during" => during, "same" => same}, spec, state, actor, fields) do
    %{"key_id" => key_id, "pubkey" => pubkey} = DomainSpec.resource(spec, name)["signer"]

    Enum.any?(state[name], fn {_, record} ->
      record.status in during and record.fields[key_id] == actor.key_id and
        record.fields[pubkey] == actor.pubkey and agree?(same, record.fields, fields)
    end)
  end

  defp result({:create, _, to}, nil, request),
    do: {:ok, %{fields: request.fields, status: to, version: 0}}

  defp result({:create, _, _}, _, _), do: {:error, :exists}
  defp result({:move, _, _}, nil, _), do: {:error, :unknown_record}

  defp result({:move, from, to}, record, request) do
    cond do
      record.version != request.version -> {:error, :stale_version}
      record.status not in from -> {:error, {:wrong_status, record.status}}
      true -> {:ok, %{record | status: to, version: record.version + 1}}
    end
  end

  defp fits(resource, others, record) do
    taken =
      for %{"each" => each, "within" => within, "during" => during} <- resource["exclusive"],
          record.status in during,
          field <- each,
          value = record.fields[field],
          {_, other} <- others,
          other.status in during and other.fields[field] == value,
          agree?(within, other.fields, record.fields),
          do: field

    if taken == [], do: :ok, else: {:error, {:taken, hd(taken)}}
  end

  defp agree?(names, a, b), do: Enum.all?(names, &(a[&1] == b[&1]))
end
