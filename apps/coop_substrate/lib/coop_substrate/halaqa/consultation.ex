defmodule CoopSubstrate.Halaqa.Consultation do
  @moduledoc """
  How a circle decides from what is already established: follow, resolve by
  cited proofs, or refer.

  Implements `spec/consultation.md` of `larsbx/halaqa.io`, whose laws are proved
  there about a model (`formal/Consultation.lean`). The tests hold this module to
  that specification's vectors and to every course the model enumerates.

  Pure. It issues no ruling and authorizes nothing: `BuzzBridge` still requires
  a delegation. The caller supplies three facts from the circle's own records,
  never from the agent's proposal:

    * `"inquiry"`: rules, options with their proofs, the order of steps, which
      advantage weighs at which tier, the members with their origins, and how
      many origins must concur;
    * `"reports"`: admitted `[requirement, affirms]` pairs;
    * `"responses"`: what members answered, already authenticated.

  Anything missing or malformed is an error, not an empty record: an objection
  that cannot be read must not pass for silence.
  """

  @type option :: String.t()
  @type course ::
          {:follow | :reconciled | :later, option()}
          | {:choose, [option()]}
          | {:refer, %{option() => map()}}
  @type reason ::
          :consultation_malformed | :decision_referred | :option_not_open | :concurrence_lacking

  @settlements ["reconciled", "later"]
  @steps @settlements ++ ["weighed"]

  @doc """
  The decision to take `option`, if the course allows it and enough independent
  origins stand behind it. Following an established rule needs no concurrence.
  """
  @spec decide(term(), option()) :: {:ok, map()} | {:error, reason()}
  def decide(consultation, option) do
    with {:ok, course} <- course(consultation),
         %{"inquiry" => inquiry, "reports" => reports, "responses" => responses} = consultation,
         :ok <- open(course, option),
         :ok <- concurred(course, inquiry, responses, option) do
      {:ok,
       %{
         "option" => option,
         "course" => written(course),
         "sources" => sources(course, inquiry, reports, option),
         "reports" => reports,
         "responses" => responses,
         "dissent" => Enum.reject(responses, &(&1["stance"] == "concur"))
       }}
    end
  end

  @spec course(term()) :: {:ok, course()} | {:error, :consultation_malformed}
  def course(consultation) do
    if well_formed?(consultation),
      do: {:ok, derive(consultation)},
      else: {:error, :consultation_malformed}
  end

  @doc "How many independent origins have a member standing behind `option`."
  @spec concurrence(map(), [map()], option()) :: non_neg_integer()
  def concurrence(inquiry, responses, option) do
    responses
    |> Enum.filter(&(counts?(inquiry, &1) and &1["about"] == option and &1["stance"] != "object"))
    |> Enum.uniq_by(&inquiry["members"][&1["member"]])
    |> length()
  end

  defp open({:refer, _}, _option), do: {:error, :decision_referred}
  defp open({:choose, options}, option), do: if(option in options, do: :ok, else: not_open())
  defp open({_, taken}, option), do: if(option == taken, do: :ok, else: not_open())

  defp not_open, do: {:error, :option_not_open}

  defp concurred({:follow, _}, _inquiry, _responses, _option), do: :ok

  defp concurred(_course, inquiry, responses, option) do
    if concurrence(inquiry, responses, option) >= inquiry["needed"],
      do: :ok,
      else: {:error, :concurrence_lacking}
  end

  defp written({kind, value}), do: %{Atom.to_string(kind) => value}

  # What the course rests on: the rules followed, the settlement, or the proofs.
  defp sources({:follow, _}, inquiry, reports, _), do: cited(live(inquiry, reports))
  defp sources({:choose, _}, inquiry, _, option), do: cited(inquiry["options"][option]["proofs"])
  defp sources({how, _}, inquiry, _, _), do: cited([inquiry[Atom.to_string(how)]])

  defp cited(basis), do: basis |> Enum.map(& &1["source"]) |> Enum.uniq() |> Enum.sort()

  # ── the course ──────────────────────────────────────────────────────────────

  defp derive(%{"inquiry" => inquiry, "reports" => reports, "responses" => responses}) do
    case inquiry |> live(reports) |> Enum.map(& &1["option"]) |> Enum.uniq() do
      [option] ->
        {:follow, option}

      _none_or_disagreeing ->
        resolve(inquiry, reports, Enum.filter(responses, &counts?(inquiry, &1)))
    end
  end

  defp resolve(inquiry, reports, heard) do
    pooled = reports ++ for %{"stance" => "object"} = r <- heard, do: [r["requirement"], false]
    unbeaten = unbeaten(inquiry, pooled, heard)

    Enum.find_value(inquiry["order"], &step(&1, inquiry, pooled, unbeaten)) ||
      remaining(inquiry, pooled, unbeaten)
  end

  # Weighing settles it when one option is left. A settlement on record is taken,
  # or referred if its act may not be done: what it set aside does not return.
  defp step("weighed", _inquiry, _pooled, [option]), do: {:choose, [option]}
  defp step("weighed", _inquiry, _pooled, _), do: nil

  defp step(how, inquiry, pooled, _) do
    case inquiry[how] do
      nil ->
        nil

      %{"option" => option} ->
        if permitted?(inquiry, pooled, option),
          do: {settlement(how), option},
          else: {:refer, %{option => missing(inquiry, pooled, option)}}
    end
  end

  defp settlement("reconciled"), do: :reconciled
  defp settlement("later"), do: :later

  defp remaining(inquiry, pooled, []) do
    {:refer,
     Map.new(offered(inquiry), fn option ->
       unproven = if top(inquiry, option), do: %{}, else: %{"proof" => "none cited"}
       {option, Map.merge(missing(inquiry, pooled, option), unproven)}
     end)}
  end

  defp remaining(_inquiry, _pooled, unbeaten), do: {:choose, unbeaten}

  defp unbeaten(inquiry, pooled, heard) do
    acceptable =
      Enum.filter(offered(inquiry), &(top(inquiry, &1) && permitted?(inquiry, pooled, &1)))

    Enum.reject(acceptable, fn option ->
      Enum.any?(acceptable, &outweighs?(inquiry, heard, &1, option))
    end)
  end

  defp offered(inquiry) do
    for {id, option} <- inquiry["options"], Map.get(option, "offered", true), do: id
  end

  # Both cite a proof: only acceptable options are compared.
  defp outweighs?(inquiry, heard, a, b) do
    {mine, other} = {top(inquiry, a), top(inquiry, b)}

    mine > other or
      (mine == other and prefers?(inquiry, heard, mine, a, b) and
         not prefers?(inquiry, heard, mine, b, a))
  end

  defp prefers?(inquiry, heard, tier, a, b) do
    Enum.any?(heard, fn r ->
      r["stance"] == "prefer" and r["about"] == b and r["better"] == a and
        tier in Map.get(inquiry["advantages"], r["advantage"], [])
    end)
  end

  # The highest tier any proof cited for the option reaches.
  defp top(inquiry, option) do
    inquiry["options"][option]
    |> Map.get("proofs", [])
    |> Enum.map(& &1["tier"])
    |> Enum.max(fn -> nil end)
  end

  # The established rules that apply here and whose act may be done.
  defp live(inquiry, reports) do
    Enum.filter(inquiry["rules"], fn rule ->
      applies?(rule, reports) and permitted?(inquiry, reports, rule["option"])
    end)
  end

  defp applies?(%{"conditions" => [], "impediments" => []}, _reports), do: false

  defp applies?(rule, reports) do
    Enum.all?(rule["conditions"], &(status(&1, reports) == "holds")) and
      Enum.all?(rule["impediments"], fn impediment ->
        case status(impediment["requirement"], reports) do
          "fails" -> true
          "unresolved" -> is_integer(impediment["absent_by_maxim"])
          _ -> false
        end
      end)
  end

  defp permitted?(inquiry, reports, option) do
    required = inquiry["options"][option]["requires"]
    required != [] and Enum.all?(required, &(status(&1, reports) == "holds"))
  end

  defp missing(inquiry, reports, option) do
    for requirement <- inquiry["options"][option]["requires"],
        status = status(requirement, reports),
        status != "holds",
        into: %{},
        do: {requirement, status}
  end

  defp status(requirement, reports) do
    case {[requirement, true] in reports, [requirement, false] in reports} do
      {true, false} -> "holds"
      {false, true} -> "fails"
      {true, true} -> "contested"
      {false, false} -> "unresolved"
    end
  end

  # A member's answer counts, and one other than plain concurrence needs grounds.
  defp counts?(inquiry, response) do
    is_map_key(inquiry["members"], response["member"]) and
      (response["stance"] == "concur" or response["grounds"] != [])
  end

  # ── shape ───────────────────────────────────────────────────────────────────

  defp well_formed?(%{"inquiry" => %{"options" => %{} = options} = inquiry} = consultation) do
    known? = &is_map_key(options, &1)

    inquiry?(inquiry, known?) and
      list_of?(consultation["reports"], &match?([r, b] when is_binary(r) and is_boolean(b), &1)) and
      list_of?(consultation["responses"], &response?(&1, known?))
  end

  defp well_formed?(_), do: false

  defp inquiry?(inquiry, known?) do
    map_of?(inquiry["options"], &option?/1) and
      list_of?(inquiry["rules"], &rule?(&1, known?)) and
      map_of?(inquiry["advantages"], &tiers?/1) and
      map_of?(inquiry["members"], &text?/1) and
      tier?(inquiry["needed"]) and
      list_of?(inquiry["order"], &(&1 in @steps)) and
      inquiry["order"] == Enum.uniq(inquiry["order"]) and
      Enum.all?(@settlements, &settled?(inquiry, &1, known?))
  end

  # A settlement outside the circle's order would be on record and never used.
  defp settled?(inquiry, how, known?) do
    case inquiry[how] do
      nil ->
        true

      %{"option" => option, "source" => source} ->
        known?.(option) and text?(source) and how in inquiry["order"]

      _ ->
        false
    end
  end

  defp option?(%{"requires" => requires} = option) do
    list_of?(requires, &text?/1) and is_boolean(Map.get(option, "offered", true)) and
      list_of?(
        Map.get(option, "proofs", []),
        &(is_map(&1) and tier?(&1["tier"]) and text?(&1["source"]))
      )
  end

  defp option?(_), do: false

  defp rule?(%{"option" => option, "source" => source} = rule, known?) do
    known?.(option) and text?(source) and list_of?(rule["conditions"], &text?/1) and
      list_of?(rule["impediments"], &(is_map(&1) and text?(&1["requirement"])))
  end

  defp rule?(_, _), do: false

  defp response?(%{"member" => member, "about" => about, "grounds" => grounds} = r, known?) do
    text?(member) and known?.(about) and list_of?(grounds, &text?/1) and stance?(r, known?)
  end

  defp response?(_, _), do: false

  defp stance?(%{"stance" => "concur"}, _), do: true
  defp stance?(%{"stance" => "object", "requirement" => r}, _), do: text?(r)

  defp stance?(%{"stance" => "prefer", "better" => better, "advantage" => advantage}, known?),
    do: known?.(better) and text?(advantage)

  defp stance?(_, _), do: false

  defp list_of?(list, valid?), do: is_list(list) and Enum.all?(list, valid?)

  defp map_of?(map, valid?),
    do: is_map(map) and Enum.all?(map, fn {key, value} -> text?(key) and valid?.(value) end)

  defp tiers?(tiers), do: list_of?(tiers, &tier?/1)
  defp tier?(n), do: is_integer(n) and n >= 0
  defp text?(value), do: is_binary(value) and value != ""
end
