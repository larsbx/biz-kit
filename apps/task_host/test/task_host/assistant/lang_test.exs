defmodule TaskHost.Assistant.LangTest do
  use ExUnit.Case, async: true

  alias TaskHost.Assistant.Lang

  defp check(text), do: Lang.check(text, Lang.library())

  describe "accepts the closed subset and returns one canonical statement" do
    test "references, forward references and inline calls" do
      text = """
      root = Reply([intro, Metric("Past due", "3"), t])
      intro = Text("Three tasks are late.")
      t = TaskTable("Late", [TaskRow("t1", "Ship", "queued", "today")])
      """

      assert {:ok, canonical, tree} = check(text)

      assert canonical ==
               ~s|root = Reply([Text("Three tasks are late."), Metric("Past due", "3"), | <>
                 ~s|TaskTable("Late", [TaskRow("t1", "Ship", "queued", "today")])])|

      assert {"Reply", [[{"Text", _}, {"Metric", ["Past due", "3"]}, {"TaskTable", _}]]} = tree
      assert Lang.task_ids(tree) == MapSet.new(["t1"])
    end

    test "omitted optional props are absent, null optional props are dropped" do
      assert {:ok, ~s|root = Reply([Metric("a", "b")])|, _} =
               check(~s|root = Reply([Metric("a", "b", null)])|)
    end

    test "string escapes round-trip as JSON strings" do
      assert {:ok, canonical, {"Reply", [[{"Text", [text]}]]}} =
               check(~S|root = Reply([Text("he said \"hi\"\nnext é")])|)

      assert text == "he said \"hi\"\nnext é"
      assert canonical == ~S|root = Reply([Text("he said \"hi\"\nnext é")])|
    end

    test "one wrapping code fence and blank lines are tolerated" do
      assert {:ok, ~s|root = Reply([Text("a")])|, _} =
               check("```openui\n\nroot = Reply([Text(\"a\")])\n\n```")
    end

    test "prefill and section buttons" do
      assert {:ok, _, tree} =
               check(
                 ~s|root = Reply([OpenSection("Late work", "overdue"), | <>
                   ~s|Prefill("Add todo", "t9", "add_todo", "Call the carrier")])|
               )

      assert Lang.task_ids(tree) == MapSet.new(["t9"])
    end
  end

  describe "refuses the whole program" do
    for {name, text, reason} <- [
          {"unknown component", ~s|root = Reply([Bogus("x")])|, :unknown_component},
          {"missing required", ~s|root = Reply([Metric("x")])|, :missing_argument},
          {"type mismatch", ~s|root = Reply([Metric("x", 2)])|, :type_mismatch},
          {"excess args", ~s|root = Reply([Text("a", "b")])|, :excess_arguments},
          {"null required", ~s|root = Reply([Text(null)])|, :type_mismatch},
          {"component not allowed in slot", ~s|root = Reply([TaskRow("t", "a", "b")])|,
           :type_mismatch},
          {"wrong root", ~s|root = Text("a")|, :invalid_root},
          {"no root", ~s|a = Reply([])|, :invalid_root},
          {"duplicate statement", "root = Reply([])\nroot = Reply([])", :duplicate_statement},
          {"orphan statement", "root = Reply([])\nx = Text(\"a\")", :orphan_statement},
          {"unresolved reference", ~s|root = Reply([x])|, :unresolved_reference},
          {"cycle", "root = Reply([a])\na = Reply([root])", :type_mismatch},
          {"self cycle", "root = Reply([a])\na = TaskTable(\"t\", [a])", :type_mismatch},
          {"action", ~s|root = Reply([Text(@OpenUrl("https://x"))])|, :syntax},
          {"state variable", "$x = 1\nroot = Reply([])", :syntax},
          {"ternary", ~s|root = $c ? Reply([]) : Reply([])|, :syntax},
          {"object literal", ~s|root = Reply([Text({a: 1})])|, :syntax},
          {"query", ~s|q = Query("t")\nroot = Reply([q])|, :unknown_component},
          {"comment", "// c\nroot = Reply([])", :syntax},
          {"single quotes", ~s|root = Reply([Text('a')])|, :syntax},
          {"trailing comma", ~s|root = Reply([Text("a"),])|, :syntax},
          {"enum outside set", ~s|root = Reply([OpenSection("x", "assistant")])|, :type_mismatch},
          {"bad identifier", ~s|root = Reply([Prefill("x", "../t", "cancel", "r")])|,
           :type_mismatch},
          {"html is just text but control chars are not", ~s|root = Reply([Text("a\\u0000")])|,
           :type_mismatch},
          {"empty", "", :invalid_root},
          {"two statements on one line", ~s|root = Reply([]) a = Text("x")|, :syntax}
        ] do
      @text text
      @reason reason
      test name do
        assert check(@text) == {:error, @reason}
      end
    end

    test "bounds: text size, list length, string length, node count" do
      assert check(String.duplicate(" ", 32_769)) == {:error, :too_large}

      many = Enum.map_join(1..51, ", ", fn _ -> ~s|Text("a")| end)
      assert check("root = Reply([#{many}])") == {:error, :too_large}

      long = String.duplicate("a", 2_001)
      assert check(~s|root = Reply([Text("#{long}")])|) == {:error, :too_large}

      # Shared references expand; the expanded tree is bounded, not the source.
      rows = Enum.map_join(1..50, ", ", fn _ -> "r" end)

      text = """
      root = Reply([#{Enum.map_join(1..50, ", ", fn _ -> "t" end)}])
      t = TaskTable("x", [#{rows}])
      r = TaskRow("t1", "a", "b")
      """

      assert check(text) == {:error, :too_large}
    end
  end

  test "a recursive library still refuses cycles" do
    {:ok, library} =
      Lang.load_library(%{
        "version" => 1,
        "root" => "Box",
        "components" => [
          %{
            "name" => "Box",
            "description" => "b",
            "props" => [%{"name" => "children", "type" => %{"list" => ["Box"]}}]
          }
        ]
      })

    assert Lang.check("root = Box([a])\na = Box([b])\nb = Box([a])", library) == {:error, :cycle}
    assert {:ok, "root = Box([Box([])])", _} = Lang.check("root = Box([a])\na = Box([])", library)
  end

  test "the library is closed and well-formed" do
    library = Lang.library()
    assert library.root == "Reply"

    assert Map.keys(library.components) |> Enum.sort() ==
             ~w(Metric OpenSection Prefill Reference References Reply TaskRow TaskTable Text)

    assert {:error, :invalid_library} = Lang.load_library(%{"version" => 2})

    assert {:error, :invalid_library} =
             Lang.load_library(%{
               "version" => 1,
               "root" => "Reply",
               "components" => [
                 %{
                   "name" => "Reply",
                   "description" => "r",
                   "props" => [%{"name" => "x", "type" => %{"list" => ["Nope"]}}]
                 }
               ]
             })
  end

  test "the system prompt lists every component signature and forbids the rest" do
    prompt = Lang.prompt(Lang.library())

    for signature <- [
          "Reply(blocks: [Text | Metric | TaskTable | References | OpenSection | Prefill])",
          "Metric(label: string, value: string, note?: string, tasks?: [TaskRow])",
          "Prefill(label: string, task_id: identifier, action: \"add_todo\" | \"cancel\" | \"reopen\", text: string)"
        ] do
      assert prompt =~ signature
    end

    assert prompt =~ "root = Reply("
    assert prompt =~ "No @actions"
  end

  test "the committed vectors are the gate's own canonical output" do
    # assets/assistant/test/library.test.mjs parses the same vectors with
    # OpenUI and expects the same trees.
    encode = fn
      f, {name, args} -> [name, Enum.map(args, &f.(f, &1))]
      f, list when is_list(list) -> Enum.map(list, &f.(f, &1))
      _, v -> v
    end

    vectors =
      Path.expand("../../fixtures/assistant-programs.json", __DIR__)
      |> File.read!()
      |> Jason.decode!()

    assert length(vectors) >= 7

    for %{"input" => input, "canonical" => canonical, "tree" => tree} <- vectors do
      assert {:ok, ^canonical, checked} = check(input)
      assert encode.(encode, checked) == tree
      # Canonical output is a fixed point.
      assert {:ok, ^canonical, _} = check(canonical)
    end
  end
end
