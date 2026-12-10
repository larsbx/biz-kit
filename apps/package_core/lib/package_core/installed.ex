defmodule PackageCore.Installed do
  @moduledoc """
  A standalone product installed for its holder: what `PackageCore.permits?/2`
  reads. Nothing in `PackageCore` removes or expires it (K7, S4).
  """

  @enforce_keys [:holder, :seller, :product, :lock, :pins]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          holder: String.t(),
          seller: String.t(),
          product: String.t(),
          lock: String.t(),
          pins: [%{String.t() => String.t()}]
        }
end
