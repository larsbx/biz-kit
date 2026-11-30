unless Code.ensure_loaded?(FormalVectors), do: Code.require_file("formal_vectors.ex", __DIR__)

defmodule RestaurantCore.Formal.KeyFenceVectorsTest do
  @moduledoc """
  The committed vectors of `restaurant_core.key_fence` (formal/registry.json), as this app's
  copy of the vector reader reads them: the bytes the Lean kernel certifies against
  `BizKitKeyFence.P` (formal/lean/BizKitKeyFenceCheck.lean) are the bytes the link replays,
  and nothing outside the app is read. The adapter and `FormalVectors.replay/2` come with the
  link through RestaurantCore.Admission.
  """
  use ExUnit.Case, async: true

  @vectors Path.expand("../fixtures/formal/key_fence.vec", __DIR__)

  test "the reader takes the committed vectors of both instances, each probe a code per event" do
    file = FormalVectors.read!(@vectors)
    assert file.obligation == "restaurant_core.key_fence"
    assert file.vectors |> Enum.map(& &1.instance) |> Enum.uniq() |> Enum.sort() == ["I0", "I1"]

    for vector <- file.vectors, step <- vector.steps, codes <- step.probes do
      assert length(codes) == length(Map.fetch!(file.alphabet, vector.instance))
      assert Enum.all?(codes, &Map.has_key?(file.codes, &1))
    end
  end
end
