defmodule PackageCore.Wire do
  @moduledoc """
  A standalone package and its runtime licence as JSON documents, for a
  buyer with no Biz-kit (gate N3). Binary values travel as Base64.

    * `biz-kit.package.v1`: the release, its lock preimage
      (`BizKit.Extension.ReleaseLock.preimage/1`, which hashes to the
      release's lock), the pins and each component's bytes. The same for
      every buyer.
    * `biz-kit.runtime-licence.v1`: every field of a `RuntimeLicence`, the
      issue date as ISO 8601.

  Decoding checks shape only: a document decodes when every field has its
  type, and the checks of `PackageCore.install_wire/5` judge the rest. The
  browser verifier (`StorefrontCore`'s `verify.html`) decodes the same way.
  """

  alias BizKit.Extension.ReleaseLock
  alias PackageCore.{Package, RuntimeLicence}

  @package "biz-kit.package.v1"
  @licence "biz-kit.runtime-licence.v1"
  @release ~w(id version source_commit manifest_sha256)
  @fields ~w(id holder seller product source_commit lock scope key_id)

  @spec package(Package.t()) :: map()
  def package(%Package{} = p) do
    {:ok, preimage} = ReleaseLock.preimage(p.manifest)

    %{
      "schema" => @package,
      "release" => p.release,
      "lock_preimage" => Base.encode64(preimage),
      "pins" => p.pins,
      "payloads" => Map.new(p.payloads, fn {app, bytes} -> {app, Base.encode64(bytes)} end)
    }
  end

  @spec licence(RuntimeLicence.t()) :: map()
  def licence(%RuntimeLicence{} = l) do
    @fields
    |> Map.new(&{&1, Map.fetch!(l, String.to_existing_atom(&1))})
    |> Map.merge(%{
      "schema" => @licence,
      "pins" => l.pins,
      "issued_on" => Date.to_iso8601(l.issued_on),
      "signature" => Base.encode64(l.signature)
    })
  end

  @doc "A wire package as a `Package` with no manifest, and its lock preimage."
  @spec decode_package(term()) :: {:ok, Package.t(), binary()} | {:error, :malformed}
  def decode_package(%{"schema" => @package, "release" => %{} = release} = doc) do
    with true <- Enum.all?(@release, &is_binary(release[&1])),
         {:ok, preimage} <- base64(doc["lock_preimage"]),
         {:ok, pins} <- pins(doc["pins"]),
         {:ok, payloads} <- payloads(doc["payloads"]) do
      {:ok, %Package{release: release, manifest: nil, pins: pins, payloads: payloads}, preimage}
    else
      _ -> {:error, :malformed}
    end
  end

  def decode_package(_), do: {:error, :malformed}

  @spec decode_licence(term()) :: {:ok, RuntimeLicence.t()} | {:error, :malformed}
  def decode_licence(%{"schema" => @licence} = doc) do
    with true <- Enum.all?(@fields, &is_binary(doc[&1])),
         {:ok, pins} <- pins(doc["pins"]),
         {:ok, issued_on} <- date(doc["issued_on"]),
         {:ok, signature} <- base64(doc["signature"]) do
      fields = Map.new(@fields, &{String.to_existing_atom(&1), doc[&1]})

      {:ok,
       struct!(
         RuntimeLicence,
         Map.merge(fields, %{pins: pins, issued_on: issued_on, signature: signature})
       )}
    else
      _ -> {:error, :malformed}
    end
  end

  def decode_licence(_), do: {:error, :malformed}

  defp pins(pins) when is_list(pins) do
    if Enum.all?(pins, &pin?/1), do: {:ok, pins}, else: :error
  end

  defp pins(_), do: :error

  defp pin?(%{"app" => a, "version" => v, "sha256" => s} = pin) when map_size(pin) == 3,
    do: Enum.all?([a, v, s], &is_binary/1)

  defp pin?(_), do: false

  defp payloads(%{} = payloads) do
    Enum.reduce_while(payloads, {:ok, %{}}, fn {app, b64}, {:ok, acc} ->
      case base64(b64) do
        {:ok, bytes} -> {:cont, {:ok, Map.put(acc, app, bytes)}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp payloads(_), do: :error

  defp base64(value) when is_binary(value), do: Base.decode64(value)
  defp base64(_), do: :error

  defp date(value) when is_binary(value) do
    if value =~ ~r/\A\d{4}-\d{2}-\d{2}\z/, do: Date.from_iso8601(value), else: :error
  end

  defp date(_), do: :error
end
