defmodule Mix.Tasks.DomainSpec do
  @shortdoc "Checks a written specification and makes what follows from it"
  @moduledoc """
  Checks a `domain-spec.v1` document, prints its digest, and writes what is asked for:

      mix domain_spec assignments.json --text assignments.md \\
        --lean BizKitDispatchAssignmentsV1.lean --histories histories.json

    * `--text`: what a person reads before approving it;
    * `--lean`: the Lean term of the same document, in a module named after the file;
    * `--histories`: requests with the machine's answers, for a checker in any language
      (formal/link/lean/DomainSpecV1Agreement.lean is one).
  """
  use Mix.Task

  alias ProofBankCore.DomainSpec
  alias ProofBankCore.DomainSpec.{Conformance, Lean, Text}

  @impl true
  def run(args) do
    {opts, files} =
      OptionParser.parse!(args, strict: [text: :string, lean: :string, histories: :string])

    path = if match?([_], files), do: hd(files), else: Mix.raise("give one document")

    spec =
      case path |> File.read!() |> DomainSpec.parse() do
        {:ok, spec} -> spec
        {:error, {at, why}} -> Mix.raise("#{path}: #{at}: #{inspect(why)}")
      end

    for {kind, file} <- opts, do: File.write!(file, make(kind, spec, file))
    Mix.shell().info("#{spec["id"]} revision #{spec["revision"]}: #{DomainSpec.digest(spec)}")
  end

  defp make(:text, spec, _), do: Text.render(spec)
  defp make(:lean, spec, file), do: Lean.render(spec, Path.basename(file, ".lean"))

  defp make(:histories, spec, _) do
    for history <- Conformance.histories(spec, histories: 100) do
      for {request, answer, _} <- history do
        Map.put(request, :records, with({:error, _} <- answer, do: nil) |> records())
      end
    end
    |> :json.encode(fn
      nil, _ -> "null"
      value, encode -> :json.encode_value(value, encode)
    end)
  end

  # Every record after an admitted request; nil after a refused one.
  defp records(nil), do: nil
  defp records({:ok, state}), do: Map.new(state, fn {name, rows} -> {name, Map.values(rows)} end)
end
