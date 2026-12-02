# The toy fence as code, for formal_vectors_test.exs and the suites it runs in a fresh `elixir`.
#
# toy.vec is the file `check.sh --self-test` proves BizKitVectorsSelfTest.toySpec computes.
defmodule FormalVectorsTest.Toy do
  @moduledoc """
  The toy fence as code: a gate is a set of `{key, holder}`; `claim` is refused while
  another holder binds the key, `release` is refused for an unbound key. `ctx.bug`
  plants one adapter or code fault, carried on the envelope.
  """
  @behaviour FormalVectors.Adapter

  @impl true
  def setup(_ctx), do: %{bug: nil}

  @impl true
  def genesis("plain", _instance, _ctx), do: MapSet.new()
  def genesis("seeded", _instance, _ctx), do: MapSet.new([{"k1", "h1"}])

  @impl true
  def gamma(["claim", k, h], _gate, i, ctx),
    do: %{type: :claim, key: k, holder: h, id: i, bug: ctx.bug}

  def gamma(["release", k], _gate, i, ctx), do: %{type: :release, key: k, id: i, bug: ctx.bug}
  def gamma(["note", n], _gate, i, ctx), do: %{type: :note, note: n, id: i, bug: ctx.bug}

  @impl true
  def alpha_event(%{type: :claim, bug: :sec, key: k}, _gate, _ctx), do: ["claim", k, "h1"]
  def alpha_event(%{type: :release, bug: :sec_release}, _gate, _ctx), do: ["release", "k0"]
  def alpha_event(%{type: :claim, key: k, holder: h}, _gate, _ctx), do: ["claim", k, h]
  def alpha_event(%{type: :release, key: k}, _gate, _ctx), do: ["release", k]
  def alpha_event(%{type: :note, note: n}, _gate, _ctx), do: ["note", n]

  @impl true
  def judge(%{type: :claim, bug: :fd, key: "k1"}, _gate), do: {:error, :taken}

  def judge(%{type: :claim, key: k, holder: h}, gate),
    do:
      if(Enum.any?(gate, fn {key, holder} -> key == k and holder != h end),
        do: {:error, :taken},
        else: :ok
      )

  def judge(%{type: :release, bug: :unexpected}, _gate), do: {:error, :boom}

  def judge(%{type: :release, key: k}, gate),
    do: if(Enum.any?(gate, &(elem(&1, 0) == k)), do: :ok, else: {:error, :unbound})

  def judge(%{type: :note, bug: :fr_refused}, _gate), do: {:error, :refused}
  def judge(%{type: :note}, _gate), do: :ok

  @impl true
  def rho({:error, :taken}, %{bug: :fd, key: "k1"}, _gate), do: ["ok"]
  def rho({:error, :taken}, %{bug: :rule}, _gate), do: ["fence", "other"]
  def rho(:ok, _env, _gate), do: ["ok"]
  def rho({:error, :taken}, _env, _gate), do: ["fence", "taken"]
  def rho({:error, :unbound}, _env, _gate), do: ["domain", "unbound"]
  def rho(other, _env, _gate), do: ["unexpected" | String.split(inspect(other))]

  @impl true
  def fold(%{type: :claim, key: k, holder: h}, gate), do: MapSet.put(gate, {k, h})

  def fold(%{type: :release, key: k}, gate),
    do: gate |> Enum.reject(&(elem(&1, 0) == k)) |> MapSet.new()

  def fold(%{type: :note, bug: bug}, gate) when bug in [:fr, :fr_refused],
    do: MapSet.put(gate, {"k2", "h2"})

  def fold(%{type: :note}, gate), do: gate

  @impl true
  def alpha(gate, _ctx), do: MapSet.new(gate, fn {k, h} -> ["b", k, h] end)

  @impl true
  def pi(["ghost" | _]), do: nil
  def pi(line), do: line

  @impl true
  def types, do: ["claim", "release"]

  @impl true
  def frame_types, do: []
end
