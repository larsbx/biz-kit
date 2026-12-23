defmodule ProofBankCore.DomainSpec.Text do
  @moduledoc """
  What a person reads before approving a `ProofBankCore.DomainSpec`: Markdown made
  from the parts that decide, one fixed sentence for each, beside the rules in the
  owner's words that the author says they implement. Whether they do is what the
  reader judges.
  """

  alias ProofBankCore.DomainSpec

  @spec render(DomainSpec.t()) :: String.t()
  def render(spec) do
    [
      "# #{prose(spec["title"])}",
      prose(spec["purpose"]),
      "`#{spec["id"]}`, revision #{spec["revision"]}. Digest `#{DomainSpec.digest(spec)}`.",
      "## The rules, in the owner's words",
      list(for r <- spec["rules"], do: "**#{r["id"]}**: #{prose(r["statement"])}"),
      "## What will be enforced",
      "Whatever is not listed here is refused, and a refused request changes nothing. " <>
        "Fields never change once written. Every change of status names the version it " <>
        "saw, and is refused if the record has changed since.",
      spec["roles"] != [] &&
        list(for r <- spec["roles"], do: "Role **#{r["name"]}**: #{prose(r["text"])}."),
      Enum.map(spec["resources"], &resource/1),
      "### Tools an agent may call",
      tools(spec["tools"])
    ]
    |> List.flatten()
    |> Enum.filter(& &1)
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp resource(r) do
    [
      "### #{r["name"]}",
      prose(r["text"]),
      list(
        [
          "Identified by #{names(r["key"], "and")}. That combination is used once and never again.",
          r["required"] != [] && "Always has #{names(r["required"], "and")}.",
          r["optional"] != [] && "May have #{names(r["optional"], "and")}.",
          r["signer"] &&
            "Names a signer by `#{r["signer"]["key_id"]}` and `#{r["signer"]["pubkey"]}`.",
          finals(r)
        ]
        |> Enum.filter(& &1)
      ),
      "What can happen to it:",
      list(Enum.map(r["actions"], &action(&1, r)) ++ Enum.map(r["exclusive"], &exclusive(&1, r)))
    ]
  end

  defp finals(r) do
    left = Enum.flat_map(r["actions"], &(&1 |> DomainSpec.step() |> elem(1)))

    case r["statuses"] -- left do
      [] -> "No status is final."
      finals -> "Final once #{names(finals, "or")}."
    end
  end

  defp action(a, r) do
    does =
      case DomainSpec.step(a) do
        {:create, _, to} -> "makes a new #{r["name"]}, #{to}"
        {:move, from, to} -> "takes it from #{Enum.join(from, " or ")} to #{to}"
      end

    "**#{a["name"]}** #{does}. Allowed for #{Enum.map_join(a["by"], ", or ", &by/1)}. #{cites(a)}"
  end

  defp by(%{"role" => role}), do: "the role #{role}"

  defp by(%{"holder" => holder, "during" => during, "same" => same}) do
    scope = if same == [], do: "", else: " with the same #{names(same, "and")}"
    "the signer named by a #{holder} that is #{Enum.join(during, " or ")}#{scope}"
  end

  defp exclusive(e, r) do
    each =
      case e["each"] do
        [one] -> "The same `#{one}` is"
        many -> "The same #{names(many, "or")} (each on its own) is"
      end

    where = if e["within"] == [], do: "", else: " with the same #{names(e["within"], "and")}"

    "#{each} never on two records of #{r["name"]}#{where} while both are " <>
      "#{Enum.join(e["during"], " or ")}. What would break this is refused. #{cites(e)}"
  end

  defp tools([]), do: "None."

  defp tools(tools),
    do:
      list(
        for t <- tools,
            do:
              "**#{t["name"]}** asks for #{t["action"]} of #{t["resource"]}, " <>
                "with the authority of whoever the agent acts for."
      )

  defp cites(part), do: "(#{Enum.join(part["rules"], ", ")})"
  defp list(items), do: Enum.map_join(items, "\n", &("- " <> &1))

  defp names(names, word) do
    case Enum.map(names, &"`#{&1}`") do
      [one] -> one
      many -> Enum.join(Enum.drop(many, -1), ", ") <> " #{word} " <> List.last(many)
    end
  end

  # The author's words stay words: they cannot add a heading, a link or a tag.
  defp prose(text), do: String.replace(text, ~r/[\\`*_\[\]<>#|~!]/, "\\\\\\0")
end
