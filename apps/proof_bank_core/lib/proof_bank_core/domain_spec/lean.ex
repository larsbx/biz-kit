defmodule ProofBankCore.DomainSpec.Lean do
  @moduledoc """
  A `ProofBankCore.DomainSpec` as a Lean module: the `BizKitDomainSpecV1.Spec` that
  `BizKitDomainSpecV1`'s theorems speak about. What a person reads and Lean does not
  (titles, texts, the rules' wording) is left out; the digest says which document it was.
  """

  alias ProofBankCore.DomainSpec

  @spec render(DomainSpec.t(), String.t()) :: String.t()
  def render(spec, module) do
    """
    import BizKitDomainSpecV1

    /-! Generated from `#{spec["id"]}` revision #{spec["revision"]}, digest
    `#{DomainSpec.digest(spec)}`,
    by `ProofBankCore.DomainSpec.Lean`. Do not edit: change the document. -/

    namespace #{module}
    open BizKitDomainSpecV1

    def spec : Spec where
      resources := [
    #{Enum.map_join(spec["resources"], ",\n", &resource/1)}]
      tools := #{list(spec["tools"], &"(#{s(&1["name"])}, #{s(&1["resource"])}, #{s(&1["action"])})")}

    end #{module}
    """
  end

  defp resource(r) do
    signer =
      case r["signer"] do
        nil -> "none"
        %{"key_id" => k, "pubkey" => p} -> "some (#{s(k)}, #{s(p)})"
      end

    """
        { name := #{s(r["name"])}
          key := #{ss(r["key"])}
          required := #{ss(r["required"])}
          optional := #{ss(r["optional"])}
          signer := #{signer}
          exclusive := #{lines(r["exclusive"], &exclusive/1)}
          actions := #{lines(r["actions"], &action/1)} }\
    """
  end

  defp exclusive(e),
    do: "⟨#{ss(e["each"])}, #{ss(e["within"])}, #{ss(e["during"])}⟩"

  defp action(a) do
    step =
      case DomainSpec.step(a) do
        {:create, _, to} -> ".create #{s(to)}"
        {:move, from, to} -> ".move #{ss(from)} #{s(to)}"
      end

    "⟨#{s(a["name"])}, #{list(a["by"], &by/1)}, #{step}⟩"
  end

  defp by(%{"role" => role}), do: ".role #{s(role)}"
  defp by(b), do: ".holder #{s(b["holder"])} #{ss(b["during"])} #{ss(b["same"])}"

  # Every string here matched a name pattern: letters, digits and underscores.
  defp s(name), do: ~s("#{name}")
  defp ss(names), do: list(names, &s/1)
  defp list(items, f), do: "[#{Enum.map_join(items, ", ", f)}]"
  defp lines([], _), do: "[]"
  defp lines(items, f), do: "[\n        #{Enum.map_join(items, ",\n        ", f)}]"
end
