alias BizKit.UI.FieldAlgebra

ctx = %{type: :string, required: true, mode: :context}
qty = %{type: :positive_int, required: true, mode: :input}
rules = %{"merchant" => ctx, "quantity" => qty}
hidden = %{"merchant" => %{ctx | mode: :internal}}
empty = %{"" => ctx}

cases = [
  {"exact", rules, rules},
  {"missing", Map.delete(rules, "quantity"), rules},
  {"extra", Map.put(rules, "extra", qty), rules},
  {"scope_input", put_in(rules, ["merchant", :mode], :input), rules},
  {"wrong_type", put_in(rules, ["quantity", :type], :int), rules},
  {"optional", put_in(rules, ["quantity", :required], false), rules},
  {"required_hidden", hidden, hidden},
  {"empty_name", empty, empty}
]
for {label, ds, rs} <- cases do
  IO.puts(label <> "\t" <> if(FieldAlgebra.check(ds, rs), do: "1", else: "0"))
end
