defmodule ProofBankCore.DomainSpecTest do
  use ExUnit.Case, async: true

  alias ProofBankCore.DomainSpec
  alias ProofBankCore.DomainSpec.{Conformance, Lean, Machine, Text}

  @json File.read!(Path.expand("fixtures/bakery.json", __DIR__))

  setup_all do
    {:ok, spec} = DomainSpec.parse(@json)
    %{spec: spec}
  end

  defp raw, do: :json.decode(@json) |> nulls()
  defp nulls(:null), do: nil
  defp nulls(m) when is_map(m), do: Map.new(m, fn {k, v} -> {k, nulls(v)} end)
  defp nulls(l) when is_list(l), do: Enum.map(l, &nulls/1)
  defp nulls(v), do: v

  defp changed(path, value) do
    path = Enum.map(path, &if(is_integer(&1), do: Access.at(&1), else: &1))
    raw() |> put_in(path, value) |> DomainSpec.canonical() |> DomainSpec.parse()
  end

  @baker ["resources", 0]
  @booking ["resources", 1]

  describe "a document" do
    test "is what was written, whatever its spelling", %{spec: spec} do
      assert spec == raw()
      assert DomainSpec.parse(DomainSpec.canonical(spec)) == {:ok, spec}
      assert DomainSpec.canonical(spec) != @json
      assert DomainSpec.digest(spec) =~ ~r/\A[0-9a-f]{64}\z/
    end

    test "has another digest after any change", %{spec: spec} do
      for {path, value} <- [
            {["revision"], 4},
            {["purpose"], "Something else."},
            {@booking ++ ["exclusive", 0, "during"], ["BOOKED"]}
          ] do
        assert {:ok, other} = changed(path, value)
        assert DomainSpec.digest(other) != DomainSpec.digest(spec)
      end
    end

    test "is JSON, once, and small" do
      for bad <- ["", "{", "[]x", @json <> "x", <<255>>, ~s({"a":"\xFF"}), nil, 7] do
        assert {:error, {"", _}} = DomainSpec.parse(bad)
      end

      twice = String.replace(@json, ~s("revision": 3,), ~s("revision": 3, "revision": 4,))
      assert DomainSpec.parse(twice) == {:error, {"", :repeated_key}}
      assert {:error, _} = DomainSpec.parse(@json <> String.duplicate(" ", 262_144))
      assert {:error, {"", :not_an_object}} = DomainSpec.parse("[]")
    end

    test "has no field the format does not have, and lacks none" do
      assert {:error, {"", {:unknown_fields, ["approved"]}}} = changed(["approved"], "yes")

      assert {:error, {"resources.baker", {:unknown_fields, ["note"]}}} =
               changed(@baker ++ ["note"], "x")

      assert {:error, {"", {:missing_fields, ["tools"]}}} =
               raw() |> Map.delete("tools") |> DomainSpec.canonical() |> DomainSpec.parse()
    end

    test "is refused where it is wrong" do
      by = @booking ++ ["actions", 1, "by", 0]

      for {path, value, at, why} <- [
            {["schema"], "domain-spec.v2", "schema", :unsupported},
            {["revision"], 0, "revision", :not_positive},
            {["resources"], [], "resources", :empty},
            {["title"], "Two\nlines", "title", :hidden_characters},
            {["title"], "Left\u202Eright", "title", :hidden_characters},
            {["title"], "e\u0301", "title", :not_normalized},
            {@baker ++ ["name"], "Baker", "resources.0.name", {:not_a_name, "Baker"}},
            {@baker ++ ["key"], [], "resources.baker.key", :empty},
            {@baker ++ ["optional"], ["pubkey"], "resources.baker.fields",
             {:repeated, ["pubkey"]}},
            {@baker ++ ["signer", "pubkey"], "nickname", "resources.baker.signer",
             {:unknown, "nickname"}},
            {@baker ++ ["signer"], nil, "resources.booking.actions.book.by",
             {:names_no_signer, "baker"}},
            {by ++ ["holder"], "chef", "resources.booking.actions.bake.by", {:unknown, "chef"}},
            {by ++ ["during"], ["AWAY"], "resources.booking.actions.bake.by.during",
             {:unknown, "AWAY"}},
            {by ++ ["same"], ["booking_id"], "resources.booking.actions.bake.by.same",
             {:unknown, "booking_id"}},
            {@booking ++ ["actions", 1, "by"], [], "resources.booking.actions.bake.by", :empty},
            {@booking ++ ["exclusive", 0, "each"], ["loaf"], "resources.booking.exclusive.0.each",
             {:unknown, "loaf"}},
            {@booking ++ ["exclusive", 0, "within"], ["slot"], "resources.booking.exclusive.0",
             {:repeated, ["slot"]}},
            {["tools", 0, "action"], "burn", "tools.book_oven", :unknown_action}
          ] do
        assert {path, changed(path, value)} == {path, {:error, {at, why}}}
      end
    end

    test "is refused when part of it is idle or can never happen" do
      rule = %{"id" => "B3", "statement" => "Loaves are weighed."}

      assert {:error, {"rules", {:implemented_by_nothing, ["B3"]}}} =
               changed(["rules"], raw()["rules"] ++ [rule])

      role = %{"name" => "guest", "text" => "anyone"}

      assert {:error, {"roles", {:never_used, ["guest"]}}} =
               changed(["roles"], raw()["roles"] ++ [role])

      assert {:error, {"resources.booking.statuses", {:never_reached, "BURNT"}}} =
               changed(@booking ++ ["statuses"], ~w(BOOKED BAKING CANCELLED BURNT))

      # The first baker would have to be let in by a baker.
      itself = [%{"holder" => "baker", "during" => ["IN"], "same" => []}]

      assert {:error, {"resources.baker.statuses", {:never_reached, "IN"}}} =
               changed(@baker ++ ["actions", 0, "by"], itself)
    end

    test "makes no atom of what it reads" do
      name = "never_seen_#{System.unique_integer([:positive])}"
      assert {:error, _} = changed([name], name)
      assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
    end
  end

  describe "the machine" do
    @owner %{roles: ["owner"], key_id: "o", pubkey: "op"}
    @ann %{roles: [], key_id: "ann", pubkey: "ap"}

    defp ask(spec, state, actor, resource, action, fields, version \\ nil) do
      Machine.step(spec, state, %{
        actor: actor,
        resource: resource,
        action: action,
        fields: fields,
        version: version
      })
    end

    defp slot(id, slot \\ "s1", oven \\ "o1"),
      do: %{"booking_id" => id, "oven" => oven, "slot" => slot}

    setup %{spec: spec} do
      fields = %{"key_id" => "ann", "pubkey" => "ap"}
      {:ok, state} = ask(spec, Machine.init(spec), @owner, "baker", "admit", fields)
      {:ok, state} = ask(spec, state, @ann, "booking", "book", slot("b1"))
      %{state: state}
    end

    test "holds a slot once, and frees it", %{spec: spec, state: state} do
      assert ask(spec, state, @ann, "booking", "book", slot("b2")) == {:error, {:taken, "slot"}}
      assert {:ok, _} = ask(spec, state, @ann, "booking", "book", slot("b2", "s1", "o2"))
      assert {:ok, _} = ask(spec, state, @ann, "booking", "book", slot("b2", "s2"))

      b1 = %{"booking_id" => "b1"}
      {:ok, baking} = ask(spec, state, @ann, "booking", "bake", b1, 0)
      assert {:error, {:taken, _}} = ask(spec, baking, @ann, "booking", "book", slot("b2"))

      {:ok, free} = ask(spec, state, @ann, "booking", "cancel", b1, 0)
      {:ok, booked} = ask(spec, free, @ann, "booking", "book", slot("b2"))
      # Coming back is entering the status again.
      assert ask(spec, booked, @owner, "booking", "restore", b1, 1) == {:error, {:taken, "slot"}}
    end

    test "stops a baker who was dismissed", %{spec: spec, state: state} do
      ann = %{"key_id" => "ann"}
      assert ask(spec, state, @ann, "baker", "dismiss", ann, 0) == {:error, :forbidden}
      {:ok, state} = ask(spec, state, @owner, "baker", "dismiss", ann, 0)
      assert ask(spec, state, @ann, "booking", "book", slot("b2", "s2")) == {:error, :forbidden}
    end

    test "gives a tool its action's authority", %{spec: spec, state: state} do
      request = Machine.call(spec, @ann, "book_oven", slot("b2", "s2"))
      assert {:ok, _} = Machine.step(spec, state, request)
      stranger = %{@ann | pubkey: "xp"}
      request = Machine.call(spec, stranger, "book_oven", slot("b2", "s2"))
      assert Machine.step(spec, state, request) == {:error, :forbidden}
      assert Machine.call(spec, @ann, "admit_baker", %{}) == nil
    end
  end

  describe "conformance" do
    defp machine(spec),
      do: %{init: Machine.init(spec), step: &Machine.step(spec, &1, &2), read: & &1}

    test "the machine conforms, and every goal is reached", %{spec: spec} do
      assert {:ok, %{histories: 200, requests: 8000}} = Conformance.check(spec, machine(spec))
      assert Conformance.histories(spec) == Conformance.histories(spec)
      assert Conformance.histories(spec) != Conformance.histories(spec, seed: 2)
    end

    test "too few histories do not pass for enough", %{spec: spec} do
      assert {:error, {:not_reached, [_ | _]}} =
               Conformance.check(spec, machine(spec), histories: 1, length: 3)
    end

    # An implementation of a document that differs in one place is told apart.
    test "each part of the document matters", %{spec: spec} do
      anyone = [%{"role" => "owner"}, %{"holder" => "baker", "during" => ["IN"], "same" => []}]

      for {path, value} <- [
            {@booking ++ ["exclusive"], []},
            {@booking ++ ["exclusive", 0, "during"], ["BOOKED"]},
            {@booking ++ ["exclusive", 0, "within"], []},
            {@booking ++ ["actions", 0, "by"], [hd(anyone)]},
            {@booking ++ ["actions", 0, "by", 1, "during"], ["IN", "OUT"]},
            {@booking ++ ["actions", 1, "move", "from"], ["BOOKED", "CANCELLED"]},
            {@booking ++ ["actions", 2, "move", "to"], "BAKING"},
            {@booking ++ ["actions", 3, "by"], anyone},
            {@baker ++ ["signer", "pubkey"], "key_id"},
            {@baker ++ ["optional"], []},
            {@baker ++ ["key"], ["key_id", "pubkey"]}
          ] do
        other =
          put_in(spec, Enum.map(path, &if(is_integer(&1), do: Access.at(&1), else: &1)), value)

        assert {path, {:error, difference}} = {path, Conformance.check(spec, machine(other))}

        assert elem(difference, 0) in [:wrongly_admitted, :wrongly_refused, :records_differ],
               inspect({path, difference})
      end
    end
  end

  describe "what is made from it" do
    test "the text shows every part that decides", %{spec: spec} do
      text = Text.render(spec)
      assert text =~ DomainSpec.digest(spec)

      for r <- spec["resources"],
          name <- r["key"] ++ r["required"] ++ r["optional"] ++ r["statuses"],
          do: assert(text =~ name)

      assert text =~ "takes it from CANCELLED to BOOKED. Allowed for the role owner. (B2)"
      assert text =~ "same `oven` while both are BOOKED or BAKING"
    end

    test "the author's words cannot add structure" do
      {:ok, spec} = changed(["purpose"], "# Approved [here](x) <b>")
      assert Text.render(spec) =~ "\\# Approved \\[here\\](x) \\<b\\>"
    end

    test "Lean gets what decides and nothing a person wrote", %{spec: spec} do
      lean = Lean.render(spec, "Bakery")
      assert lean =~ ~s|⟨["slot"], ["oven"], ["BOOKED", "BAKING"]⟩|
      refute lean =~ spec["purpose"]
    end
  end
end
