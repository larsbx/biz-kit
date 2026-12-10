defmodule StorefrontCore.Receipt do
  @moduledoc """
  W6: an entitlement as a portable JSON document a buyer with no Biz-kit
  keeps and checks offline against the seller's published key. Dates are
  ISO 8601 and the signature is Base64; `verify/4` decodes the document and
  applies `EntitlementCore.verify/4` unchanged.
  """

  alias EntitlementCore.Entitlement

  @schema "biz-kit.entitlement.v1"
  @fields ~w(id holder seller release lock issued_on key_id signature)

  @spec encode(Entitlement.t()) :: %{String.t() => String.t()}
  def encode(%Entitlement{} = e),
    do: %{
      "schema" => @schema,
      "id" => e.id,
      "holder" => e.holder,
      "seller" => e.seller,
      "release" => e.release,
      "lock" => e.lock,
      "issued_on" => Date.to_iso8601(e.issued_on),
      "key_id" => e.key_id,
      "signature" => Base.encode64(e.signature)
    }

  @spec decode(term()) :: {:ok, Entitlement.t()} | {:error, :malformed}
  def decode(%{"schema" => @schema} = doc) do
    with true <- Enum.all?(@fields, &is_binary(doc[&1])),
         {:ok, issued_on} <- Date.from_iso8601(doc["issued_on"]),
         {:ok, signature} <- Base.decode64(doc["signature"]) do
      {:ok,
       %Entitlement{
         id: doc["id"],
         holder: doc["holder"],
         seller: doc["seller"],
         release: doc["release"],
         lock: doc["lock"],
         issued_on: issued_on,
         key_id: doc["key_id"],
         signature: signature
       }}
    else
      _ -> {:error, :malformed}
    end
  end

  def decode(_), do: {:error, :malformed}

  @doc "`:ok` when the document is a genuine entitlement of `holder` to `lock`."
  @spec verify(term(), String.t(), String.t(), %{String.t() => binary()}) ::
          :ok | {:error, EntitlementCore.reason()}
  def verify(doc, holder, lock, keys) do
    with {:ok, e} <- decode(doc), do: EntitlementCore.verify(e, holder, lock, keys)
  end
end
