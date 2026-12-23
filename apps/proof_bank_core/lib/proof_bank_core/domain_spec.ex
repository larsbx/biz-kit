defmodule ProofBankCore.DomainSpec do
  @moduledoc """
  `domain-spec.v1`: a business domain as a document a person can approve
  (docs/architecture/2026-12-22-domain-spec-v1.md).

  `parse/1` reads the JSON strictly and refuses what is ill-formed or can never
  happen: an unknown field, a name that refers to nothing, a rule nothing
  implements, a status nothing reaches, an action nobody could ever take. What it
  returns is the document itself, string keys and all; no input becomes an atom.

  What a document means is defined in Lean (formal/lean/BizKitDomainSpecV1.lean) and
  run by `ProofBankCore.DomainSpec.Machine`. A parsed document is well-formed, not
  approved: an approval names a `digest/1`, and is the host's to record.
  """

  @schema "domain-spec.v1"
  @max_bytes 262_144

  @name ~r/\A[a-z][a-z0-9_]{0,63}\z/
  @status ~r/\A[A-Z][A-Z0-9_]{0,63}\z/
  @id ~r/\A[A-Za-z0-9][A-Za-z0-9._-]{0,79}\z/
  # No line breaks, control or invisible formatting characters in what a person reads.
  @hidden ~r/[\p{C}\p{Zl}\p{Zp}]/u

  @type t :: %{String.t() => term()}
  @type problem :: {at :: String.t(), why :: term()}

  @spec parse(binary()) :: {:ok, t()} | {:error, problem()}
  def parse(json) when is_binary(json) and byte_size(json) <= @max_bytes do
    spec = decode(json)
    document(spec)
    {:ok, spec}
  catch
    {:problem, at, why} -> {:error, {at, why}}
  end

  def parse(_), do: {:error, {"", :not_a_document}}

  @doc "Reads a document `parse/1` accepted before, without judging it again."
  @spec read(binary()) :: t()
  def read(json), do: decode(json)

  @doc "The document's one spelling: sorted keys, no spaces. The order of lists is part of it."
  @spec canonical(t()) :: binary()
  def canonical(spec), do: spec |> encode() |> IO.iodata_to_binary()

  @doc "SHA-256 of `canonical/1`: what an approval names."
  @spec digest(t()) :: String.t()
  def digest(spec), do: :crypto.hash(:sha256, canonical(spec)) |> Base.encode16(case: :lower)

  def resource(spec, name), do: Enum.find(spec["resources"], &(&1["name"] == name))

  def action(nil, _), do: nil
  def action(resource, name), do: Enum.find(resource["actions"], &(&1["name"] == name))

  @doc "The statuses an action leaves (none when it creates) and the one it reaches."
  def step(%{"create" => to}), do: {:create, [], to}
  def step(%{"move" => %{"from" => from, "to" => to}}), do: {:move, from, to}

  # -- JSON -----------------------------------------------------------------------

  defp decode(json) do
    # A repeated key would let two readers see two documents.
    finish = fn pairs, outer ->
      map = Map.new(pairs)
      if map_size(map) != length(pairs), do: refuse("", :repeated_key)
      {map, outer}
    end

    case :json.decode(json, :ok, %{object_finish: finish, null: nil}) do
      {value, :ok, rest} -> if String.trim(rest) == "", do: value, else: refuse("", :not_json)
    end
  rescue
    _ in [ErlangError, ArgumentError, FunctionClauseError] -> refuse("", :not_json)
  end

  defp encode(map) when is_map(map) do
    pairs = for {k, v} <- Enum.sort(map), do: [:json.encode_binary(k), ?:, encode(v)]
    [?{, Enum.intersperse(pairs, ?,), ?}]
  end

  defp encode(list) when is_list(list),
    do: [?[, list |> Enum.map(&encode/1) |> Enum.intersperse(?,), ?]]

  defp encode(nil), do: "null"
  defp encode(text) when is_binary(text), do: :json.encode_binary(text)
  defp encode(n) when is_integer(n), do: Integer.to_string(n)

  # -- the document ---------------------------------------------------------------

  defp document(spec) do
    fields(spec, "", ~w(schema id revision title purpose rules roles resources tools))
    ensure(spec["schema"] == @schema, "schema", :unsupported)
    matches(spec["id"], @id, "id")
    ensure(is_integer(spec["revision"]) and spec["revision"] > 0, "revision", :not_positive)
    text(spec["title"], "title")
    text(spec["purpose"], "purpose")

    rules = named(spec["rules"], "rules", "id", @id, &rule/2)
    roles = named(spec["roles"], "roles", "name", @name, &role/2)
    named(spec["resources"], "resources", "name", @name, &shape/2)
    ensure(spec["resources"] != [], "resources", :empty)
    Enum.each(spec["resources"], &resource(&1, spec, roles, rules))
    named(spec["tools"], "tools", "name", @name, &tool(&1, &2, spec))

    parts = for r <- spec["resources"], part <- r["actions"] ++ r["exclusive"], do: part
    all(rules -- Enum.flat_map(parts, & &1["rules"]), "rules", :implemented_by_nothing)

    used = for r <- spec["resources"], a <- r["actions"], %{"role" => role} <- a["by"], do: role
    all(roles -- used, "roles", :never_used)
    possible(spec)
  end

  defp rule(rule, at) do
    fields(rule, at, ~w(id statement))
    text(rule["statement"], at <> ".statement")
  end

  defp role(role, at) do
    fields(role, at, ~w(name text))
    text(role["text"], at <> ".text")
  end

  defp tool(tool, at, spec) do
    fields(tool, at, ~w(name resource action))
    ensure(spec |> resource(tool["resource"]) |> action(tool["action"]), at, :unknown_action)
  end

  # What a resource says of itself, checked for all of them before any refers to another.
  defp shape(r, at) do
    fields(r, at, ~w(name text key required optional signer statuses exclusive actions))
    text(r["text"], at <> ".text")
    for list <- ~w(key required optional), do: names(r[list], @name, "#{at}.#{list}")
    ensure(r["key"] != [], at <> ".key", :empty)
    distinct(r["key"] ++ r["required"] ++ r["optional"], at <> ".fields")
    names(r["statuses"], @status, at <> ".statuses")
    ensure(r["statuses"] != [], at <> ".statuses", :empty)

    if signer = r["signer"] do
      fields(signer, at <> ".signer", ~w(key_id pubkey))
      within(Map.values(signer), always(r), at <> ".signer")
      distinct(Map.values(signer), at <> ".signer")
    end
  end

  defp resource(r, spec, roles, rules) do
    at = "resources." <> r["name"]
    named(r["actions"], at <> ".actions", "name", @name, &action(&1, &2, r, spec, roles, rules))
    list(r["exclusive"], at <> ".exclusive")

    for {e, n} <- Enum.with_index(r["exclusive"]) do
      at = "#{at}.exclusive.#{n}"
      fields(e, at, ~w(rules each within during))
      some(e["rules"], rules, at <> ".rules")
      some(e["each"], always(r) ++ r["optional"], at <> ".each")
      subset(e["within"], always(r), at <> ".within")
      distinct(e["each"] ++ e["within"], at)
      some(e["during"], r["statuses"], at <> ".during")
    end
  end

  defp action(a, at, r, spec, roles, rules) do
    kind = if is_map(a) and is_map_key(a, "create"), do: "create", else: "move"
    fields(a, at, ["name", "rules", "by", kind])
    some(a["rules"], rules, at <> ".rules")

    if kind == "create" do
      within([a["create"]], r["statuses"], at <> ".create")
    else
      fields(a["move"], at <> ".move", ~w(from to))
      some(a["move"]["from"], r["statuses"], at <> ".move.from")
      within([a["move"]["to"]], r["statuses"], at <> ".move.to")
    end

    list(a["by"], at <> ".by")
    ensure(a["by"] != [], at <> ".by", :empty)
    distinct(a["by"], at <> ".by")
    for by <- a["by"], do: by(by, at <> ".by", r, spec, roles)
  end

  defp by(%{"role" => role} = by, at, _, _, roles) do
    fields(by, at, ~w(role))
    within([role], roles, at)
  end

  defp by(by, at, r, spec, _) do
    fields(by, at, ~w(holder during same))
    holder = resource(spec, by["holder"])
    ensure(holder, at, {:unknown, by["holder"]})
    ensure(holder["signer"], at, {:names_no_signer, by["holder"]})
    some(by["during"], holder["statuses"], at <> ".during")
    # A move carries only the key, and a holder always has a value for these.
    subset(by["same"], r["key"], at <> ".same")
    subset(by["same"], always(holder), at <> ".same")
  end

  defp always(r), do: r["key"] ++ r["required"]

  # -- what can happen --------------------------------------------------------------

  # Every status is reached, and every action taken, by someone in some history: grow
  # the set of statuses records can have until nothing is added. It ignores what
  # exclusivity refuses, so it can miss a dead end but never invents one.
  defp possible(spec) do
    actions = for r <- spec["resources"], a <- r["actions"], do: {r["name"], a}
    reached = grow(MapSet.new(), actions)

    for r <- spec["resources"], s <- r["statuses"] do
      ensure({r["name"], s} in reached, "resources.#{r["name"]}.statuses", {:never_reached, s})
    end

    for {r, a} = action <- actions do
      ensure(open?(action, reached), "resources.#{r}.actions.#{a["name"]}", :never_possible)
    end
  end

  defp grow(reached, actions) do
    more = for {r, a} = action <- actions, open?(action, reached), do: {r, a |> step() |> elem(2)}
    grown = MapSet.union(reached, MapSet.new(more))
    if grown == reached, do: reached, else: grow(grown, actions)
  end

  defp open?({r, a}, reached) do
    {kind, from, _} = step(a)

    (kind == :create or Enum.any?(from, &({r, &1} in reached))) and
      Enum.any?(a["by"], fn
        %{"role" => _} -> true
        %{"holder" => h, "during" => during} -> Enum.any?(during, &({h, &1} in reached))
      end)
  end

  # -- checks -----------------------------------------------------------------------

  defp named(items, at, id, pattern, check) do
    list(items, at)

    for {item, n} <- Enum.with_index(items) do
      ensure(is_map(item), "#{at}.#{n}", :not_an_object)
      matches(item[id], pattern, "#{at}.#{n}.#{id}")
      check.(item, "#{at}.#{item[id]}")
    end

    names = Enum.map(items, & &1[id])
    distinct(names, at)
    names
  end

  defp fields(value, at, expected) do
    ensure(is_map(value), at, :not_an_object)
    all(Map.keys(value) -- expected, at, :unknown_fields)
    all(expected -- Map.keys(value), at, :missing_fields)
  end

  defp names(value, pattern, at) do
    list(value, at)
    Enum.each(value, &matches(&1, pattern, at))
    distinct(value, at)
  end

  defp some(value, of, at) do
    subset(value, of, at)
    ensure(value != [], at, :empty)
  end

  defp subset(value, of, at) do
    list(value, at)
    within(value, of, at)
    distinct(value, at)
  end

  defp within(values, of, at), do: Enum.each(values, &ensure(&1 in of, at, {:unknown, &1}))
  defp distinct(values, at), do: all(Enum.uniq(values -- Enum.uniq(values)), at, :repeated)
  defp list(value, at), do: ensure(is_list(value), at, :not_a_list)

  defp matches(value, pattern, at),
    do: ensure(is_binary(value) and value =~ pattern, at, {:not_a_name, value})

  defp text(value, at) do
    ensure(is_binary(value) and value != "" and String.length(value) <= 500, at, :not_a_text)
    ensure(value == String.trim(value) and not (value =~ @hidden), at, :hidden_characters)
    ensure(value == String.normalize(value, :nfc), at, :not_normalized)
  end

  defp all([], _, _), do: :ok
  defp all(items, at, why), do: refuse(at, {why, Enum.sort(items)})
  defp ensure(ok, at, why), do: if(ok, do: :ok, else: refuse(at, why))
  defp refuse(at, why), do: throw({:problem, at, why})
end
