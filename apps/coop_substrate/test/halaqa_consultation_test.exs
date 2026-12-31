defmodule CoopSubstrate.Halaqa.ConsultationTest do
  @moduledoc """
  Holds the module to `larsbx/halaqa.io` at `bb501ed`: its vectors, copied byte
  for byte, and every course `formal/ConsultationCases.lean` prints.
  """
  use ExUnit.Case, async: true

  alias CoopSubstrate.Halaqa.Consultation

  @vectors Path.expand("../priv/halaqa/consultation_vectors.json", __DIR__)
  @vectors_sha256 "eafa2edff632ba3b6b121f9ad66ccbc136c8dfb9b2bb441512daf4ec68afebea"

  # sha256 of the output of `lean --run formal/ConsultationCases.lean`, 49,152 lines.
  @model_sha256 "f1800b381a7ec9f9485856610d0872d2328e76160dcd1507412c073dca8d403c"

  defp vectors do
    bytes = File.read!(@vectors)
    assert sha256(bytes) == @vectors_sha256
    Jason.decode!(bytes)
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp consultation(inquiry, case) do
    options =
      Map.new(inquiry["options"], fn {name, option} ->
        proofs = case["proofs"][name] || Map.get(option, "proofs", [])
        {name, Map.put(option, "proofs", proofs)}
      end)

    %{
      "inquiry" =>
        inquiry
        |> Map.merge(case["settled"] || %{})
        |> Map.merge(%{"options" => options, "order" => case["order"] || inquiry["order"]}),
      "reports" => case["reports"],
      "responses" => case["responses"]
    }
  end

  defp written({:choose, options}), do: %{"choose" => Enum.sort(options)}
  defp written({kind, value}), do: %{Atom.to_string(kind) => value}

  defp expected(%{"choose" => options}), do: %{"choose" => Enum.sort(options)}
  defp expected(course), do: course

  test "every vector gives its course, acceptance and sources" do
    %{"inquiry" => inquiry, "cases" => cases} = vectors()
    assert length(cases) > 10

    for case <- cases do
      consultation = consultation(inquiry, case)
      assert {:ok, course} = Consultation.course(consultation)
      assert written(course) == expected(case["course"]), case["name"]

      for {option, accepted} <- case["accepted"] || %{} do
        assert match?({:ok, _}, Consultation.decide(consultation, option)) == accepted,
               "#{case["name"]}: #{option}"
      end

      # Sources do not depend on how many concur, so none is asked for here.
      unasked = put_in(consultation, ["inquiry", "needed"], 0)

      for {option, sources} <- case["sources"] || %{} do
        case Consultation.decide(unasked, option) do
          {:ok, decision} -> assert decision["sources"] == sources, case["name"]
          {:error, _} -> assert sources == [], case["name"]
        end
      end
    end
  end

  test "order and repetition of responses change nothing" do
    %{"inquiry" => inquiry, "cases" => cases} = vectors()

    for case <- cases do
      again = Enum.reverse(case["responses"]) ++ case["responses"]

      assert Consultation.course(consultation(inquiry, case)) ==
               Consultation.course(consultation(inquiry, %{case | "responses" => again}))
    end
  end

  # The inquiries `table` in formal/ConsultationCases.lean enumerates, in its order.
  test "every course the Lean model enumerates is the same here" do
    orders = [["reconciled", "later", "weighed"], ["later", "weighed", "reconciled"]]
    rule = %{"option" => "0", "conditions" => ["0"], "source" => "1"}
    rule = Map.put(rule, "impediments", [%{"requirement" => "1", "absent_by_maxim" => 11}])
    citations = [[[1], [1], [1]], [[1, 2], [1], [1]], [[1], [], [1]], [[2], [2], [2, 1]]]
    {one, two} = {%{"option" => "1", "source" => "0"}, %{"option" => "2", "source" => "0"}}
    settlements = [%{}, %{"reconciled" => one}, %{"later" => two}]
    settlements = settlements ++ [%{"reconciled" => one, "later" => two}]

    bases = [
      [],
      [["0", true]],
      [["1", true]],
      [["0", true], ["1", true]],
      [["0", true], ["1", false]],
      [["0", true], ["0", false], ["1", true]]
    ]

    pool = [
      said("1", "0", "concur", [], %{}),
      said("1", "0", "prefer", ["5"], %{"better" => "2", "advantage" => "1"}),
      said("2", "2", "prefer", ["6"], %{"better" => "0", "advantage" => "1"}),
      said("2", "1", "object", ["7"], %{"requirement" => "1"}),
      said("3", "1", "object", [], %{"requirement" => "1"}),
      said("9", "0", "object", ["8"], %{"requirement" => "0"}),
      said("3", "2", "prefer", ["4"], %{"better" => "1", "advantage" => "5"})
    ]

    lines =
      for order <- orders,
          rules <- [[], [rule]],
          tiers <- citations,
          settled <- settlements,
          base <- bases,
          responses <- subsets(pool) do
        inquiry =
          Map.merge(settled, %{
            "rules" => rules,
            "options" => small_options(tiers),
            "advantages" => %{"1" => [1, 2], "5" => [2]},
            "members" => %{"1" => "1", "2" => "2", "3" => "3"},
            "needed" => 1,
            "order" => order
          })

        {:ok, course} =
          Consultation.course(%{
            "inquiry" => inquiry,
            "reports" => base,
            "responses" => responses
          })

        [line(course), "\n"]
      end

    assert length(lines) == 49_152
    assert lines |> IO.iodata_to_binary() |> sha256() == @model_sha256
  end

  defp said(member, about, stance, grounds, rest) do
    Map.merge(rest, %{
      "member" => member,
      "about" => about,
      "stance" => stance,
      "grounds" => grounds
    })
  end

  defp small_options(tiers) do
    for {tiers, n} <- Enum.with_index(tiers), into: %{} do
      proofs = Enum.map(tiers, &%{"tier" => &1, "source" => "0"})
      {"#{n}", %{"requires" => ["#{rem(n, 2)}"], "proofs" => proofs}}
    end
  end

  defp subsets([]), do: [[]]

  defp subsets([first | rest]) do
    without = subsets(rest)
    without ++ Enum.map(without, &[first | &1])
  end

  defp line({:refer, _}), do: "refer"
  defp line({:choose, options}), do: "choose " <> Enum.join(options, " ")
  defp line({kind, option}), do: "#{kind} #{option}"

  describe "cases the vectors do not reach" do
    defp one_option(changes) do
      inquiry = %{
        "rules" => [],
        "options" => %{
          "go" => %{"requires" => ["ready"], "proofs" => [%{"tier" => 1, "source" => "p"}]}
        },
        "advantages" => %{},
        "members" => %{"a" => "x"},
        "needed" => 0,
        "order" => ["weighed"]
      }

      %{
        "inquiry" => Map.merge(inquiry, changes),
        "reports" => [["ready", true]],
        "responses" => []
      }
    end

    test "an act with no stated requirement is never permitted" do
      assert {:ok, {:choose, ["go"]}} = Consultation.course(one_option(%{}))

      unstated =
        put_in(one_option(%{}), ["inquiry", "options", "go", "requires"], [])

      assert {:ok, {:refer, _}} = Consultation.course(unstated)
    end

    test "an impediment nobody reported on is absent only on a cited maxim" do
      for {maxim, course} <- [{11, {:follow, "go"}}, {nil, {:choose, ["go"]}}] do
        impediment = %{"requirement" => "recalled", "absent_by_maxim" => maxim}

        rule = %{
          "option" => "go",
          "conditions" => ["ready"],
          "impediments" => [impediment],
          "source" => "r"
        }

        assert {:ok, ^course} = Consultation.course(one_option(%{"rules" => [rule]}))
      end
    end

    test "whoever objects does not stand behind the option" do
      objection = said("a", "go", "object", ["log"], %{"requirement" => "something else"})
      %{"inquiry" => inquiry} = one_option(%{})
      assert Consultation.concurrence(inquiry, [objection], "go") == 0
      assert Consultation.concurrence(inquiry, [%{objection | "stance" => "concur"}], "go") == 1
    end
  end

  describe "what cannot be read is an error, never silence" do
    defp sample do
      %{"inquiry" => inquiry, "cases" => cases} = vectors()

      with_all =
        Enum.find(
          cases,
          &(&1["settled"]["reconciled"] && &1["settled"]["later"] && &1["accepted"])
        )

      consultation(inquiry, with_all)
    end

    test "every part of the inquiry, reports and responses is required" do
      sample = sample()
      assert {:ok, _} = Consultation.course(sample)

      for path <- [
            ["inquiry"],
            ["inquiry", "rules"],
            ["inquiry", "options"],
            ["inquiry", "options", "restart"],
            ["inquiry", "options", "restart", "requires"],
            ["inquiry", "advantages"],
            ["inquiry", "members"],
            ["inquiry", "needed"],
            ["inquiry", "order"],
            ["reports"],
            ["responses"]
          ],
          broken <- [
            sample |> pop_in(path) |> elem(1)
            | Enum.map([nil, "", 3.5, [nil], -1, "x"], &put_in(sample, path, &1))
          ] do
        assert {:error, :consultation_malformed} = Consultation.course(broken), inspect(path)
      end

      for junk <- [nil, [], "", 1], do: assert({:error, _} = Consultation.course(junk))
    end

    test "a malformed entry is refused, not skipped" do
      sample = sample()
      objection = said("agent-c", "fail-over", "object", ["log"], %{"requirement" => "on-call"})

      for {path, entry} <- [
            {["responses"], Map.delete(objection, "requirement")},
            {["responses"], Map.delete(objection, "grounds")},
            {["responses"], %{objection | "stance" => "Object"}},
            {["responses"], %{objection | "about" => "unknown"}},
            {["responses"], %{objection | "member" => nil}},
            {["responses"],
             said("agent-c", "restart", "prefer", ["x"], %{"better" => "fail-over"})},
            {["reports"], ["on-call", "no"]},
            {["reports"], ["on-call"]},
            {["inquiry", "rules"], %{"option" => "restart", "source" => "s"}},
            {["inquiry", "order"], "later"},
            {["inquiry", "order"], "voted"}
          ] do
        broken = update_in(sample, path, &(&1 ++ [entry]))
        assert {:error, :consultation_malformed} = Consultation.course(broken), inspect(entry)
      end
    end

    test "a settlement the circle's order never reaches is refused" do
      broken = put_in(sample(), ["inquiry", "order"], ["later", "weighed"])
      assert {:error, :consultation_malformed} = Consultation.course(broken)
    end
  end
end
