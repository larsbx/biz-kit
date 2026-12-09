defmodule PackageCore.RuntimeLicence do
  @moduledoc """
  The runtime licence of a standalone product (P1): it lets its holder run
  that one product, at the source commit and lock it names, with exactly the bundled components
  it pins; its scope is `"run"`, so it is not a Biz-kit licence and permits
  no building or generating. Signed like a licence (O2) under its own tag,
  so it is never a licence or an entitlement. It has no expiry and names no
  membership: a copy sold stays licensed whatever the seller later does (S4).
  """

  alias LicenceCore.Canonical

  @enforce_keys [
    :id,
    :holder,
    :seller,
    :product,
    :source_commit,
    :lock,
    :pins,
    :scope,
    :issued_on,
    :key_id,
    :signature
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          holder: String.t(),
          seller: String.t(),
          product: String.t(),
          source_commit: String.t(),
          lock: String.t(),
          pins: [%{String.t() => String.t()}],
          scope: String.t(),
          issued_on: Date.t(),
          key_id: String.t(),
          signature: binary()
        }

  @tag "biz-kit.runtime-licence.v1"

  @doc "The signed bytes: every field but the signature; the pins counted, then three fields each."
  @spec payload(t()) :: binary()
  def payload(%__MODULE__{} = l) do
    pins = Enum.flat_map(l.pins, &[&1["app"], &1["version"], &1["sha256"]])

    Canonical.encode(
      @tag,
      [
        l.id,
        l.holder,
        l.seller,
        l.product,
        l.source_commit,
        l.lock,
        Integer.to_string(length(l.pins))
      ] ++
        pins ++ [l.scope, Date.to_iso8601(l.issued_on), l.key_id]
    )
  end

  @doc "Signs `licence` with `signer`, the host's key custody: payload in, signature out."
  @spec sign(t(), (binary() -> binary())) :: t()
  def sign(%__MODULE__{} = l, signer) when is_function(signer, 1),
    do: %{l | signature: signer.(payload(l))}

  @doc "Whether `value` is a runtime licence with every field well-formed."
  @spec well_formed?(term()) :: boolean()
  def well_formed?(%__MODULE__{issued_on: %Date{}, pins: pins} = l) when is_list(pins) do
    Enum.all?(
      [l.id, l.holder, l.seller, l.product, l.source_commit, l.lock, l.scope, l.key_id],
      &Canonical.text?/1
    ) and
      Enum.all?(pins, &pin?/1) and is_binary(l.signature)
  end

  def well_formed?(_), do: false

  defp pin?(%{"app" => a, "version" => v, "sha256" => s} = pin) when map_size(pin) == 3,
    do: Enum.all?([a, v, s], &Canonical.text?/1)

  defp pin?(_), do: false
end
