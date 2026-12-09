defmodule EntitlementCore.Owner do
  @moduledoc """
  A buyer's side, as pure transitions: the seller keys it pinned when it
  bought, the entitlements it holds by id, and the releases it installed.
  Only `accept/2` adds to what it holds (E2-E4) and only `install/3` to what
  it installed (E5); no function removes either (E6, S4).
  """

  alias EntitlementCore.Entitlement

  @enforce_keys [:holder, :keys]
  defstruct holder: nil, keys: %{}, held: %{}, installed: MapSet.new()

  @type t :: %__MODULE__{
          holder: String.t(),
          keys: %{String.t() => binary()},
          held: %{String.t() => Entitlement.t()},
          installed: MapSet.t(String.t())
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
      :ok when is_map_key(owner.held, entitlement.id) -> {:ok, :again, owner}
      :ok -> {:ok, :new, put_in(owner.held[entitlement.id], entitlement)}
      {:error, reason} -> {:error, reason, owner}
    end
  end

  @doc "Installs the package whose lock is `lock` from the held entitlement `id` (E5)."
  @spec install(t(), String.t(), String.t()) ::
          {:ok, t()} | {:error, :not_held | EntitlementCore.reason(), t()}
  def install(%__MODULE__{} = owner, id, lock) do
    with {:ok, entitlement} <- Map.fetch(owner.held, id) |> fetched(),
         :ok <- EntitlementCore.verify(entitlement, owner.holder, lock, owner.keys) do
      {:ok, %{owner | installed: MapSet.put(owner.installed, entitlement.release)}}
    else
      {:error, reason} -> {:error, reason, owner}
    end
  end

  @spec held(t()) :: MapSet.t(String.t())
  def held(%__MODULE__{held: held}), do: held |> Map.keys() |> MapSet.new()

  @spec installed(t()) :: MapSet.t(String.t())
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "Whether `release` runs: exactly when it is installed (E6)."
  @spec admit?(t(), String.t()) :: boolean()
  def admit?(%__MODULE__{installed: installed}, release), do: MapSet.member?(installed, release)

  defp fetched(:error), do: {:error, :not_held}
  defp fetched(ok), do: ok
end
