defmodule PackageCore.Package do
  @moduledoc """
  A standalone product: the locked release (the ExtensionV1 release-lock
  item), the manifest it ships, the pinned components with each one's
  SHA-256, and their bytes. The same package is shipped to every buyer; what
  is the buyer's own is its entitlement and runtime licence.

  A package read from its wire form (`PackageCore.Wire`) has no manifest:
  its lock is checked from the shipped preimage instead.
  """

  @enforce_keys [:release, :manifest, :pins, :payloads]
  defstruct @enforce_keys

  @type pin :: %{String.t() => String.t()}
  @type t :: %__MODULE__{
          release: %{String.t() => term()},
          manifest: map() | nil,
          pins: [pin()],
          payloads: %{String.t() => binary()}
        }

  @doc "The lowercase hex SHA-256 of a component's bytes."
  @spec digest(binary()) :: String.t()
  def digest(bytes), do: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
end
