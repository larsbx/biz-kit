defmodule CoopSubstrate.LegacyParityDiffTest do
  use ExUnit.Case, async: true

  alias CoopSubstrate.LegacyParity

  defp task(overrides \\ %{}) do
    Map.merge(
      %{
        "title" => "Write the report",
        "definition_of_done" => "Filed",
        "description" => nil,
        "state" => "inbox",
        "todos" => [%{"title" => "Draft", "state" => "open"}],
        "predecessors" => []
      },
      overrides
    )
  end

  test "identical tasks match, with nothing to explain" do
    assert %{matched: 1, missing_in_target: [], unexpected_in_target: [], differences: []} =
             LegacyParity.diff(%{"r1" => task()}, %{"r1" => task()})
  end

  test "a row on one side only is missing or unexpected, never silently dropped" do
    assert %{matched: 0, missing_in_target: ["r1"], unexpected_in_target: ["r9"]} =
             LegacyParity.diff(%{"r1" => task()}, %{"r9" => task()})
  end

  test "every differing field is reported with both values" do
    target =
      task(%{
        "state" => "completed",
        "description" => "now described",
        "todos" => [%{"title" => "Draft", "state" => "completed"}],
        "predecessors" => ["r0"]
      })

    assert %{matched: 0, differences: differences} =
             LegacyParity.diff(%{"r1" => task()}, %{"r1" => target})

    assert Enum.map(differences, &{&1.legacy_row_id, &1.field, &1.source, &1.target}) == [
             {"r1", "description", nil, "now described"},
             {"r1", "predecessors", [], ["r0"]},
             {"r1", "state", "inbox", "completed"},
             {"r1", "todos", [%{"title" => "Draft", "state" => "open"}],
              [%{"title" => "Draft", "state" => "completed"}]}
           ]
  end

  test "results are ordered by row and field, so two reports of one state are equal" do
    source = for id <- ~w(r3 r1 r2), into: %{}, do: {id, task()}
    target = for id <- ~w(r2 r3 r1), into: %{}, do: {id, task(%{"title" => "other"})}

    assert Enum.map(LegacyParity.diff(source, target).differences, & &1.legacy_row_id) ==
             ~w(r1 r2 r3)
  end
end
