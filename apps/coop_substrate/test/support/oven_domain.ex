defmodule OvenDomain do
  @moduledoc """
  A domain the core has never heard of: a bakery books each oven slot once.

  The fixture of the domain port's contract tests
  (docs/architecture/2026-12-22-domain-port.md). Like a third party's module it
  is pure and names nothing of `CoopSubstrate`.
  """

  @granted "OvenKeyGrantedV1"
  @reserved "OvenSlotReservedV1"

  def event_types do
    %{
      @granted => spec("governance", %{"key_id" => :string, "pubkey" => :pubkey}),
      @reserved => spec("oven_operator", %{"slot" => :string, "order_id" => :string})
    }
  end

  defp spec(role, fields),
    do: %{
      required_roles: [role],
      disclosure_class: :own_data,
      stream: {:payload_field, "ovens", "oven_id"},
      payload: %{required: Map.put(fields, "oven_id", :string), optional: %{}}
    }

  def init, do: %{keys: %{}, slots: %{}, seen: nil}

  def check(%{type: @granted, chapter_id: ch, signers: [signer]}, view) do
    if get_in(view.role_keys, [{ch, "governance"}, signer.key_id]) == signer.pubkey,
      do: :ok,
      else: {:error, :oven_governance_required}
  end

  # Order ids that make the fixture misbehave (rule P6).
  def check(%{payload: %{"order_id" => "raise-in-check"}}, _view), do: raise("oven on fire")
  def check(%{payload: %{"order_id" => "return-nonsense"}}, _view), do: :maybe

  def check(%{type: @reserved, chapter_id: ch, signers: [signer], payload: p}, %{ovens: ovens}) do
    cond do
      ovens.keys[{ch, p["oven_id"], signer.key_id}] != signer.pubkey -> {:error, :oven_forbidden}
      Map.has_key?(ovens.slots, slot(ch, p)) -> {:error, :oven_slot_taken}
      true -> :ok
    end
  end

  def fold(%{type: @granted, chapter_id: ch, payload: p}, %{ovens: ovens}) do
    {:bytes, pubkey} = p["pubkey"]
    put_in(ovens, [:keys, {ch, p["oven_id"], p["key_id"]}], pubkey)
  end

  def fold(%{payload: %{"order_id" => "raise-in-fold"}}, _view), do: raise("oven on fire")

  # `seen` records what the core showed the domain (rule P5).
  def fold(%{type: @reserved, chapter_id: ch, payload: p}, %{ovens: ovens} = view) do
    seen = {Enum.sort(Map.keys(view)), view.role_keys |> Map.keys() |> Enum.map(&elem(&1, 0))}
    %{put_in(ovens, [:slots, slot(ch, p)], p["order_id"]) | seen: seen}
  end

  def key_claim(%{type: @granted, payload: p}), do: {p["oven_id"], p["key_id"]}
  def key_claim(_), do: nil

  def key_holdings(ovens, chapter, pubkey),
    do: for({{^chapter, oven, key_id}, ^pubkey} <- ovens.keys, do: {oven, key_id, true})

  defp slot(ch, p), do: {ch, p["oven_id"], p["slot"]}
end
