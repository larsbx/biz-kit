defmodule ScfHost.AssistantTest do
  use ExUnit.Case, async: true

  alias ScfCore.Ledger
  alias ScfHost.{Assistant, Layout}

  defmodule ScriptedLLM do
    @moduledoc false
    @behaviour ScfHost.Assistant.LLM
    # Replies come from the calling test's script; every request is recorded.
    def request(body, _opts) do
      send(self(), {:llm_request, body})

      case Process.get(:llm_script, []) do
        [next | rest] ->
          Process.put(:llm_script, rest)
          next

        [] ->
          {:error, :script_exhausted}
      end
    end
  end

  defp book do
    {:ok, l} =
      Ledger.post(Ledger.new(), %{
        id: "signed-scf-v1:3",
        journal: "VE",
        date: ~D[2026-02-20],
        piece: "V-7",
        label: "Vente",
        lines: [
          {:debit, "411", 714_000_00},
          {:credit, "700", 600_000_00},
          {:credit, "4457", 114_000_00}
        ]
      })

    %{
      entity_id: "sarl",
      first_year: 2026,
      open_year: 2026,
      ledger: l,
      reversed: MapSet.new(),
      closures: %{},
      postings: %{3 => %{}},
      invoices: []
    }
  end

  defp script(replies), do: Process.put(:llm_script, replies)

  defp msg(content, stop \\ "end_turn"),
    do: {:ok, %{"role" => "assistant", "content" => content, "stop_reason" => stop}}

  defp text(t), do: %{"type" => "text", "text" => t}

  defp tool(id, name, input),
    do: %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}

  defp ask(text, layout \\ Layout.default()),
    do:
      Assistant.chat(book(), %{}, [%{"role" => "user", "text" => text}], layout,
        llm: ScriptedLLM,
        today: ~D[2026-03-01]
      )

  defp requests do
    receive do
      {:llm_request, body} -> [body | requests()]
    after
      0 -> []
    end
  end

  test "a layout change: set_layout is validated and becomes the new view" do
    tva =
      Map.merge(hd(Layout.default()["panels"]), %{
        "id" => "tva",
        "type" => "tva",
        "mois" => "2026-02"
      })

    new = %{Layout.default() | "panels" => [tva], "columns" => 1}

    script([
      msg(
        [
          %{"type" => "thinking", "thinking" => "", "signature" => "sig"},
          tool("t1", "set_layout", new)
        ],
        "tool_use"
      ),
      msg([text("Voilà la TVA de février.")])
    ])

    assert {:ok, %{reply: "Voilà la TVA de février.", layout: layout, changed: true}} =
             ask("montre la TVA de février")

    assert {:ok, ^layout} = Layout.validate(new)

    [first, second] = requests()
    assert first["model"] == "claude-opus-5-5"
    assert first["fallbacks"] == "default"
    assert first["output_config"]["effort"] == "medium"
    names = Enum.map(first["tools"], & &1["name"])
    assert "set_layout" in names and "scf_statements" in names
    # Read-only: no tool that writes to the ledger is offered.
    refute Enum.any?(
             names,
             &(&1 in ~w(scf_post_entry scf_reverse_entry scf_recognize_invoice scf_close_year scf_upload_piece))
           )

    assert Enum.find(first["tools"], &(&1["name"] == "set_layout"))["strict"] == true

    # The assistant turn is replayed verbatim (thinking block included), then the tool result.
    [_, assistant, results] = second["messages"]

    assert assistant["content"] == [
             %{"type" => "thinking", "thinking" => "", "signature" => "sig"},
             tool("t1", "set_layout", new)
           ]

    assert [%{"type" => "tool_result", "tool_use_id" => "t1"}] = results["content"]
  end

  test "data questions run the book's read tools; figures come from the ledger" do
    script([
      msg([tool("t1", "scf_statements", %{"mois" => "2026-02"})], "tool_use"),
      msg([text("La TVA collectée en février est de 114 000,00 DA.")])
    ])

    assert {:ok, %{changed: false, reply: reply}} = ask("combien de TVA collectée en février ?")
    assert reply =~ "114 000,00"
    [_, second] = requests()
    [%{"content" => content}] = second["messages"] |> List.last() |> Map.fetch!("content")
    assert content =~ "11400000"
  end

  test "an invalid layout is returned to the model as an error it can fix" do
    bad = %{Layout.default() | "panels" => [%{"id" => "x", "type" => "script"}]}

    script([
      msg([tool("t1", "set_layout", bad)], "tool_use"),
      msg([tool("t2", "set_layout", Layout.default())], "tool_use"),
      msg([text("Corrigé.")])
    ])

    assert {:ok, %{reply: "Corrigé.", changed: false}} = ask("affiche un script")
    [_, second, _] = requests()
    assert [%{"is_error" => true, "content" => error}] = List.last(second["messages"])["content"]
    assert error =~ "panel 0" and error =~ "type"
  end

  test "refusals, API errors and runaway loops end cleanly with the view unchanged" do
    script([{:ok, %{"role" => "assistant", "content" => [], "stop_reason" => "refusal"}}])
    assert {:error, :refusal} = ask("…")

    script([{:error, {:http, 529}}])
    assert {:error, {:llm, {:http, 529}}} = ask("…")

    script(List.duplicate(msg([tool("t", "scf_book", %{})], "tool_use"), 10))
    assert {:error, :too_many_steps} = ask("boucle")
  end

  test "history is bounded and must end with the accountant's message" do
    long =
      for i <- 1..60,
          do: %{"role" => if(rem(i, 2) == 1, do: "user", else: "assistant"), "text" => "m#{i}"}

    script([msg([text("ok")])])

    assert {:ok, _} =
             Assistant.chat(
               book(),
               %{},
               long ++ [%{"role" => "user", "text" => "fin"}],
               Layout.default(), llm: ScriptedLLM, today: ~D[2026-03-01])

    [req] = requests()
    assert length(req["messages"]) <= 21
    assert hd(req["messages"])["role"] == "user"

    assert {:error, :invalid_messages} =
             Assistant.chat(
               book(),
               %{},
               [%{"role" => "assistant", "text" => "x"}],
               Layout.default(), llm: ScriptedLLM)

    assert {:error, :invalid_messages} =
             Assistant.chat(book(), %{}, [%{"role" => "user", "text" => %{}}], Layout.default(),
               llm: ScriptedLLM
             )
  end
end
