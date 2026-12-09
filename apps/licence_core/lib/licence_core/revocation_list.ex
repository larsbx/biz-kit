defmodule LicenceCore.RevocationList do
  @moduledoc """
  A signed list of revoked licence ids. It counts only when a pinned key
  signed it (`LicenceCore.Trust.accept/2`); it can refuse a new install and
  can do nothing else.
  """

  alias LicenceCore.Canonical

  @enforce_keys [:ids, :issued_on, :key_id, :signature]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          ids: [String.t()],
          issued_on: Date.t(),
          key_id: String.t(),
          signature: binary()
        }

  @tag "biz-kit.revocations.v1"

  @doc "The signed bytes: the ids as a set (sorted, without duplicates), the date and the key id."
  @spec payload(t()) :: binary()
  def payload(%__MODULE__{} = l) do
    ids = l.ids |> Enum.uniq() |> Enum.sort()
    Canonical.encode(@tag, [Date.to_iso8601(l.issued_on), l.key_id | ids])
  end

  @spec well_formed?(term()) :: boolean()
  def well_formed?(%__MODULE__{issued_on: %Date{}, ids: ids} = l) when is_list(ids) do
    Canonical.text?(l.key_id) and is_binary(l.signature) and Enum.all?(ids, &Canonical.text?/1)
  end

  def well_formed?(_), do: false
end
