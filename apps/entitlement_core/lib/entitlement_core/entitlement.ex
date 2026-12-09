defmodule EntitlementCore.Entitlement do
  @moduledoc """
  An entitlement: the holder (a buyer's home, or a buyer without one), the
  seller, the release bought and its lock (the release's content digest), the
  issue date and the entitlement id, which is also the reconciliation id in
  both ledgers. Signed like a licence (O2): `payload/1` binds every field but
  the signature, under its own tag, so an entitlement is never a licence.
  """

  alias LicenceCore.Canonical

  @enforce_keys [:id, :holder, :seller, :release, :lock, :issued_on, :key_id, :signature]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          holder: String.t(),
          seller: String.t(),
          release: String.t(),
          lock: String.t(),
          issued_on: Date.t(),
          key_id: String.t(),
          signature: binary()
        }

  @tag "biz-kit.entitlement.v1"

  @doc "The signed bytes: every field but the signature."
  @spec payload(t()) :: binary()
  def payload(%__MODULE__{} = e) do
    Canonical.encode(@tag, [
      e.id,
      e.holder,
      e.seller,
      e.release,
      e.lock,
      Date.to_iso8601(e.issued_on),
      e.key_id
    ])
  end

  @doc "Signs `entitlement` with `signer`, the host's key custody: payload in, signature out."
  @spec sign(t(), (binary() -> binary())) :: t()
  def sign(%__MODULE__{} = e, signer) when is_function(signer, 1),
    do: %{e | signature: signer.(payload(e))}

  @doc "Whether `value` is an entitlement with every field well-formed."
  @spec well_formed?(term()) :: boolean()
  def well_formed?(%__MODULE__{issued_on: %Date{}} = e) do
    Enum.all?([e.id, e.holder, e.seller, e.release, e.lock, e.key_id], &Canonical.text?/1) and
      is_binary(e.signature)
  end

  def well_formed?(_), do: false
end
