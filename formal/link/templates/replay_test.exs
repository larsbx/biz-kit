defmodule {{MODULE}}.Formal.{{CAMEL}}ReplayTest do
  @moduledoc """
  The model-to-code link for {{ID}} (formal/link/links.json). Every trace in
  test/fixtures/formal/{{NAME}}.sequences.json drives the real code, and after
  every step the code's state, read by `alpha/1`, must equal the trace's.
  Mutants: `python3 -I formal/link/link.py mutants {{ID}}`.
  """
  use ExUnit.Case, async: false

  alias BizKit.FormalLink

  # Stage I3 removes this tag: link.py check refuses a skipped replay.
  @moduletag skip: "stage I3: implement setup_code/0, perform/2 and alpha/1"

  @sequences Path.expand("../../fixtures/formal/{{NAME}}.sequences.json", __DIR__)

  test "the code follows every committed trace of the model" do
    for {trace, i} <- Enum.with_index(FormalLink.sequences(@sequences)["traces"]) do
      FormalLink.start(trace["steps"])
      code = setup_code()
      assert alpha(code) == FormalLink.expected(trace["init"]), "trace #{i}: initial state"
      play(code, i)
      FormalLink.complete!("trace #{i}: ")
    end
  end

  defp play(code, i) do
    case FormalLink.next() do
      nil ->
        :ok

      {step, _n} = taken ->
        code = perform(code, step)
        FormalLink.compare!(alpha(code), taken, "trace #{i}: ")
        play(code, i)
    end
  end

  # A fresh instance of the real module, as the model's init describes it.
  defp setup_code, do: raise("call the real code")

  # Plays one model action through the module's real entry point.
  defp perform(_code, %{"action" => action}), do: raise("play #{action} against the real code")

  # Reads the real state in the model's variables. It reads; it never decides.
  defp alpha(_code), do: raise("read the real state")
end
