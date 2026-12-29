# Exports CoopSubstrate.Protocol.TypeRegistry as the canonical event-schema
# snapshot that the UI schema coverage gate classifies (Refs #460, wave 0).
#
#   cd apps/coop_substrate
#   MIX_ENV=test mix run --no-start ../../scripts/ui_contract/registry_export.exs OUT.json
#
# Read-only: it calls TypeRegistry.spec/1 and each merged source's
# event_types/0. It does not start an application, open a store or decide any
# mapping. Owner attribution comes from SOURCES, which must list every
# event_types/0 source merged by TypeRegistry.core_types/0 in that order, and
# then from the configured domains (config :coop_substrate, :domains);
# scripts/ui-schema-coverage.py checks both against the registry's and the
# configuration's source text, so a new merge source cannot be silently attributed to coop_substrate.

defmodule UIContract.RegistryExport do
  alias CoopSubstrate.Protocol.TypeRegistry

  @sources [
    {TaskCore.Admission, "task_core"},
    {RestaurantCore.Admission, "restaurant_core"},
    {CoopSubstrate.GroupBuys, "coop_substrate"},
    {CoopSubstrate.FederationAuthority, "coop_substrate"},
    {CoopSubstrate.CommercialAdmission, "coop_substrate"},
    {CoopSubstrate.CommercialSetoffAdmission, "coop_substrate"},
    {CoopSubstrate.WriterFence, "coop_substrate"},
    {CoopSubstrate.HistoryArchive, "coop_substrate"},
    {CoopSubstrate.Derivations, "coop_substrate"}
  ]
  @field_types ~w(any bool bytes hash int pubkey string)a

  def run do
    if Application.get_env(:coop_substrate, :extra_event_types, %{}) != %{} do
      raise "extra_event_types configured; the snapshot covers compiled sources only"
    end

    :ok = CoopSubstrate.Domains.register!()

    sources =
      @sources ++
        for {_slot, mod} <- Application.get_env(:coop_substrate, :domains, []),
            do: {mod, mod |> Application.get_application() |> Atom.to_string()}

    # core_types/0 merges later sources over earlier ones, so the last source
    # that declares a type owns it.
    owners =
      Enum.reduce(sources, %{}, fn {mod, app}, acc ->
        Enum.reduce(Map.keys(mod.event_types()), acc, &Map.put(&2, &1, {app, inspect(mod)}))
      end)

    types =
      for type <- TypeRegistry.types() do
        {:ok, spec} = TypeRegistry.spec(type)

        unless Map.keys(spec) |> Enum.sort() == [
                 :disclosure_class,
                 :payload,
                 :required_roles,
                 :stream
               ],
               do: raise("#{type}: unexpected spec keys #{inspect(Map.keys(spec))}")

        unless Map.keys(spec.payload) |> Enum.sort() == [:optional, :required],
          do: raise("#{type}: unexpected payload keys")

        {app, source} =
          Map.get(owners, type, {"coop_substrate", "CoopSubstrate.Protocol.TypeRegistry"})

        [
          {"type", type},
          {"app", app},
          {"source", source},
          {"required_roles", Enum.sort(spec.required_roles)},
          {"disclosure_class", Atom.to_string(spec.disclosure_class)},
          {"stream", inspect(spec.stream)},
          {"fields",
           fields(type, spec.payload.required, true) ++ fields(type, spec.payload.optional, false)}
        ]
      end

    [out] = System.argv()

    doc =
      encode([
        {"version", 1},
        {"sources", Enum.map(sources, fn {m, _} -> inspect(m) end)},
        {"event_types", types}
      ])

    File.write!(out, doc <> "\n")
  end

  defp fields(type, map, required) do
    for {name, kind} <- Enum.sort(map) do
      unless is_binary(name) and kind in @field_types,
        do: raise("#{type}.#{inspect(name)}: unsupported field spec #{inspect(kind)}")

      [{"name", name}, {"type", Atom.to_string(kind)}, {"required", required}]
    end
    |> Enum.sort_by(&List.keyfind(&1, "name", 0))
  end

  # Ordered, deterministic JSON: objects are keyword lists, written in the
  # order given, two-space indented.
  defp encode(value, indent \\ "")

  defp encode([{k, _} | _] = obj, indent) when is_binary(k) do
    inner = indent <> "  "

    body =
      Enum.map_join(obj, ",\n", fn {k, v} ->
        inner <> JSON.encode!(k) <> ": " <> encode(v, inner)
      end)

    "{\n" <> body <> "\n" <> indent <> "}"
  end

  defp encode([], _), do: "[]"

  defp encode(list, indent) when is_list(list) do
    if Enum.all?(list, &is_binary/1) do
      JSON.encode!(list)
    else
      inner = indent <> "  "
      "[\n" <> Enum.map_join(list, ",\n", &(inner <> encode(&1, inner))) <> "\n" <> indent <> "]"
    end
  end

  defp encode(v, _), do: JSON.encode!(v)
end

UIContract.RegistryExport.run()
