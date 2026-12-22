defmodule ProofBankCore.DomainSpec.Conformance do
  @moduledoc """
  Holds an implementation to a `ProofBankCore.DomainSpec` by histories made from the
  document: no Lean, Quint or hand-written cases needed.

  An implementation is a map:

    * `init`: its empty state;
    * `step`: `fn state, request -> {:ok, state} | {:error, reason} end`, with the
      requests of `ProofBankCore.DomainSpec.Machine`;
    * `read`: `fn state -> records end`, its records in the machine's shape.

  After every request the verdict and the records must be the machine's: conditions
  S2 and S3 of the domain specification, on finitely many histories. *Which* refusal
  is given is not compared. `check/3` also fails when the histories did not reach
  everything in `goals/1`, so passing says at least that each action was admitted and
  refused for every reason the document gives.
  """

  alias ProofBankCore.DomainSpec
  alias ProofBankCore.DomainSpec.Machine

  # Few values, so that they meet; more for what tells one record from the next.
  @values ~w(a b)
  @ids ~w(a b c d)
  @stranger %{roles: [], key_id: "stranger", pubkey: "stranger-pub"}
  # The second has the first's key id, the third its public key.
  @keys [{"k1", "p1"}, {"k1", "p2"}, {"k2", "p1"}, {"k2", "p2"}]

  @spec check(DomainSpec.t(), map(), keyword()) ::
          {:ok, %{histories: pos_integer(), requests: non_neg_integer()}} | {:error, term()}
  def check(spec, impl, opts \\ []) do
    histories = histories(spec, opts)
    seen = for {_, _, label} <- Enum.concat(histories), into: MapSet.new(), do: label

    with [] <- Enum.reject(goals(spec), &(&1 in seen)),
         nil <- Enum.find_value(histories, &differs(&1, spec, impl)) do
      {:ok, %{histories: length(histories), requests: histories |> Enum.concat() |> length()}}
    else
      goals when is_list(goals) -> {:error, {:not_reached, goals}}
      difference -> {:error, difference}
    end
  end

  @doc """
  Histories as lists of `{request, expected, label}`, the same for the same options:
  `histories` (default 200), `length` (40) and `seed` (1).
  """
  def histories(spec, opts \\ []) do
    rand = :rand.seed_s(:exsss, Keyword.get(opts, :seed, 1))
    length = Keyword.get(opts, :length, 40)

    1..Keyword.get(opts, :histories, 200)
    |> Enum.map_reduce(rand, fn _, rand -> history(spec, length, rand) end)
    |> elem(0)
  end

  @doc "What the histories must reach: `{resource, action, outcome}`."
  def goals(spec) do
    for r <- spec["resources"], a <- r["actions"], outcome <- outcomes(a, r, spec) do
      {r["name"], a["name"], outcome}
    end
  end

  defp outcomes(action, r, spec) do
    {kind, from, to} = DomainSpec.step(action)

    # A move between two statuses that both hold takes nothing new.
    held =
      for e <- r["exclusive"],
          to in e["during"] and (kind == :create or from -- e["during"] != []),
          field <- e["each"],
          do: field

    specific =
      case kind do
        :create ->
          [:exists]

        :move ->
          # A status is only worth trying if a record can have it.
          wrong = if r["statuses"] -- from == [], do: [], else: [:wrong_status]
          [:unknown_record, :stale_version | wrong]
      end

    roles = Enum.map(spec["roles"], & &1["name"])
    admits = for %{"role" => role} <- action["by"], do: role
    wrong_role = if roles -- admits == [], do: [], else: [:wrong_role]
    holder = if Enum.any?(action["by"], &is_map_key(&1, "holder")), do: [:impostor], else: []

    [:admitted, :invalid_input, :stranger] ++
      specific ++ wrong_role ++ holder ++ Enum.map(held, &{:taken, &1})
  end

  defp differs(history, spec, impl) do
    history
    |> Enum.reduce_while({impl.init, []}, fn {request, expected, _}, {state, past} ->
      past = [request | past]

      case {impl.step.(state, request), expected} do
        {{:ok, next}, {:ok, records}} ->
          if impl.read.(next) == records,
            do: {:cont, {next, past}},
            else: {:halt, {:records_differ, Enum.reverse(past), records, impl.read.(next)}}

        {{:error, _}, {:error, _}} ->
          {:cont, {state, past}}

        {{:ok, _}, {:error, reason}} ->
          {:halt, {:wrongly_admitted, Enum.reverse(past), reason}}

        {{:error, reason}, {:ok, _}} ->
          {:halt, {:wrongly_refused, Enum.reverse(past), reason}}
      end
    end)
    |> case do
      {_state, past} when is_list(past) ->
        if impl.read.(impl.init) == Machine.init(spec), do: nil, else: :init_differs

      difference ->
        difference
    end
  end

  # -- making histories ---------------------------------------------------------------

  defp history(spec, length, rand) do
    {steps, {_, rand}} =
      Enum.map_reduce(1..length, {Machine.init(spec), rand}, fn _, {state, rand} ->
        {{request, label}, rand} = request(spec, state, rand)

        case Machine.step(spec, state, request) do
          {:ok, next} ->
            {{request, {:ok, next}, goal(request, label || :admitted)}, {next, rand}}

          {:error, why} ->
            {{request, {:error, why}, goal(request, label || outcome(why))}, {state, rand}}
        end
      end)

    {steps, rand}
  end

  defp outcome({:wrong_status, _}), do: :wrong_status
  defp outcome(why), do: why

  defp goal(request, label), do: {request.resource, request.action, label}

  # Of some requests drawn at random, one that is as the mode wants: in order, in order
  # but for one thing (and labelled so if that is what makes it refused), or refused
  # for what the records say. Left to chance, most are merely forbidden.
  @modes [:any, :sound, :sound, :sound, :spoiled, :spoiled, :taken, :refused]

  defp request(spec, state, rand) do
    {mode, rand} = pick(@modes, rand)
    {drawn, rand} = Enum.map_reduce(1..24, rand, fn _, rand -> draw(spec, state, rand) end)
    wanted = Enum.find(drawn, hd(drawn), &wanted?(mode, Machine.step(spec, state, &1)))

    if mode == :spoiled do
      {{label, spoiled}, rand} = wanted |> spoil(spec) |> pick(rand)
      sound = match?({:ok, _}, Machine.step(spec, state, wanted))
      refused = match?({:error, _}, Machine.step(spec, state, spoiled))
      {{spoiled, if(sound and refused, do: label)}, rand}
    else
      {{wanted, nil}, rand}
    end
  end

  defp wanted?(:any, _), do: true
  defp wanted?(mode, {:ok, _}), do: mode in [:sound, :spoiled]
  defp wanted?(:taken, {:error, why}), do: match?({:taken, _}, why)

  defp wanted?(:refused, {:error, why}),
    do: why in [:exists, :unknown_record] or match?({:wrong_status, _}, why)

  defp wanted?(_, _), do: false

  defp draw(spec, state, rand) do
    {{r, a}, rand} = pick(for(r <- spec["resources"], a <- r["actions"], do: {r, a}), rand)
    {actor, rand} = pick(actors(spec), rand)
    {kind, _, _} = DomainSpec.step(a)
    {fields, rand} = values(r, kind, rand)
    record = state[r["name"]][Machine.key(r, fields)]
    version = if kind == :move, do: (record && record.version) || 0

    {%{actor: actor, resource: r["name"], action: a["name"], fields: fields, version: version},
     rand}
  end

  defp actors(spec) do
    holders = for {key_id, pubkey} <- @keys, do: %{roles: [], key_id: key_id, pubkey: pubkey}
    [@stranger | Enum.map(spec["roles"], &role/1)] ++ holders
  end

  defp role(%{"name" => name}), do: %{roles: [name], key_id: name, pubkey: name <> "-pub"}

  # Fields share their values, so that kinds which must not mix have the chance to.
  defp values(r, kind, rand) do
    {required, optional} = if kind == :create, do: {r["required"], r["optional"]}, else: {[], []}
    {optional, rand} = Enum.flat_map_reduce(optional, rand, &pick([[&1], []], &2))
    names = r["key"] ++ required ++ optional

    {fields, rand} =
      Enum.map_reduce(names, rand, fn f, rand ->
        {value, rand} = pick(if(f == List.last(r["key"]), do: @ids, else: @values), rand)
        {{f, value}, rand}
      end)

    {{key_id, pubkey}, rand} = pick(@keys, rand)
    signer = r["signer"] || %{"key_id" => nil, "pubkey" => nil}
    named = %{signer["key_id"] => key_id, signer["pubkey"] => pubkey}
    {Map.new(fields, fn {f, value} -> {f, Map.get(named, f, value)} end), rand}
  end

  defp spoil(request, spec) do
    actor = request.actor
    fields = request.fields
    v = request.version

    [
      {:stranger, %{request | actor: @stranger}},
      {:impostor, %{request | actor: %{actor | pubkey: "impostor-pub", roles: []}}},
      {:impostor, %{request | actor: %{actor | key_id: "impostor", roles: []}}},
      {:unknown_action, %{request | action: "no_such_action"}},
      {:invalid_input, %{request | fields: Map.delete(fields, fields |> Map.keys() |> hd())}},
      {:invalid_input, %{request | fields: Map.put(fields, "no_such_field", "a")}}
    ] ++
      for(r <- spec["roles"], do: {:wrong_role, %{request | actor: role(r)}}) ++
      if(v, do: [{:stale_version, %{request | version: v + 1}}], else: []) ++
      if(v && v > 0, do: [{:stale_version, %{request | version: v - 1}}], else: [])
  end

  defp pick(list, rand) do
    {n, rand} = :rand.uniform_s(length(list), rand)
    {Enum.at(list, n - 1), rand}
  end
end
