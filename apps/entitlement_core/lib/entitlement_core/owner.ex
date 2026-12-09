defmodule EntitlementCore.Owner do
  @moduledoc """
  A buyer's side, as pure transitions: the seller keys it pinned when it
  bought, the entitlements it holds and the releases it installed. Ids and
  release names are each seller's own, so a home names an entitlement by
  `{seller, id}` and an install by `{seller, release}`: the same id or release
  from two sellers is two things. Only `accept/2` adds to what it holds
  (E2-E4) and only `install/3` to what it installed (E5); no function removes
  either (E6, S4).
  """

  alias EntitlementCore.Entitlement

  @enforce_keys [:holder, :keys]
  defstruct holder: nil, keys: %{}, held: %{}, installed: MapSet.new()

  @typedoc "A seller and its id or release name."
  @type ref :: {String.t(), String.t()}
  @type t :: %__MODULE__{
          holder: String.t(),
          keys: %{String.t() => binary()},
          held: %{ref() => Entitlement.t()},
          installed: MapSet.t(ref())
        }

  @spec new(String.t(), %{String.t() => binary()}) :: t()
  def new(holder, keys) when is_binary(holder) and is_map(keys),
    do: %__MODULE__{holder: holder, keys: keys}

  @doc """
  Records `entitlement` if it verifies for this holder (E2, E3); again
  is `:again` and changes nothing (E4); a refusal changes nothing.
  """
  @spec accept(t(), term()) :: {:ok, :new | :again, t()} | {:error, EntitlementCore.reason(), t()}
  def accept(%__MODULE__{} = owner, entitlement) do
    lock = if Entitlement.well_formed?(entitlement), do: entitlement.lock

    case EntitlementCore.verify(entitlement, owner.holder, lock, owner.keys) do
      :ok when is_map_key(owner.held, {entitlement.seller, entitlement.id}) ->
        {:ok, :again, owner}

      :ok ->
        {:ok, :new, put_in(owner.held[{entitlement.seller, entitlement.id}], entitlement)}

      {:error, reason} ->
        {:error, reason, owner}
    end
  end

  @doc "Installs the package whose lock is `lock` from the held entitlement `{seller, id}` (E5)."
  @spec install(t(), ref(), String.t()) ::
          {:ok, t()} | {:error, :not_held | EntitlementCore.reason(), t()}
  def install(%__MODULE__{} = owner, {_seller, _id} = ref, lock) do
    with {:ok, entitlement} <- Map.fetch(owner.held, ref) |> fetched(),
         :ok <- EntitlementCore.verify(entitlement, owner.holder, lock, owner.keys) do
      {:ok,
       %{
         owner
         | installed: MapSet.put(owner.installed, {entitlement.seller, entitlement.release})
       }}
    else
      {:error, reason} -> {:error, reason, owner}
    end
  end

  @doc "The ids this home holds from `seller`."
  @spec held(t(), String.t()) :: MapSet.t(String.t())
  def held(%__MODULE__{held: held}, seller),
    do: for({^seller, id} <- Map.keys(held), into: MapSet.new(), do: id)

  @spec installed(t()) :: MapSet.t(ref())
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "Whether `{seller, release}` runs: exactly when it is installed (E6)."
  @spec admit?(t(), ref()) :: boolean()
  def admit?(%__MODULE__{installed: installed}, {_seller, _release} = ref),
    do: MapSet.member?(installed, ref)

  defp fetched(:error), do: {:error, :not_held}
  defp fetched(ok), do: ok
end
