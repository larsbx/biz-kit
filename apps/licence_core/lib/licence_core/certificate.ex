defmodule LicenceCore.Certificate do
  @moduledoc """
  A licence certificate: the licensee (a home), the release line, the issue
  date and the licence id, with the id of the key that signed them and its
  Ed25519 signature over `payload/1`, which binds every field.
  """

  alias LicenceCore.Canonical

  @enforce_keys [:id, :licensee, :line, :issued_on, :key_id, :signature]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          licensee: String.t(),
          line: pos_integer(),
          issued_on: Date.t(),
          key_id: String.t(),
          signature: binary()
        }

  @tag "biz-kit.licence.v1"

  @doc "The signed bytes: every field but the signature."
  @spec payload(t()) :: binary()
  def payload(%__MODULE__{} = c) do
    Canonical.encode(@tag, [
      c.id,
      c.licensee,
      Integer.to_string(c.line),
      Date.to_iso8601(c.issued_on),
      c.key_id
    ])
  end

  @doc "Whether `value` is a certificate with every field well-formed."
  @spec well_formed?(term()) :: boolean()
  def well_formed?(%__MODULE__{issued_on: %Date{}} = c) do
    Canonical.text?(c.id) and Canonical.text?(c.licensee) and Canonical.text?(c.key_id) and
      is_integer(c.line) and c.line > 0 and is_binary(c.signature)
  end

  def well_formed?(_), do: false
end
