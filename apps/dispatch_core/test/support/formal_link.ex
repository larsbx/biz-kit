defmodule BizKit.FormalLink do
  @moduledoc """
  The ExUnit side of a model-to-code link (formal/link/README.md). Canonical
  copy: formal/link/formal_link.ex; every app with a replay holds a
  byte-identical copy in test/support (`link.py check` compares them).

  A replay test reads its committed sequences with `sequences/1`, plays each
  sequence's steps against the real code, and after every step calls
  `compare!/3` with the code's state as read by its abstraction function. The
  harness keeps the step queue (`start/1`, `next/0`), counts comparisons, and
  `complete!/1` asserts that every step was compared, except at most one step
  the sequence ended on before the code could show its effect (`unsettled/0`).

  The abstraction function only reads: it maps observable code state to the
  model's variables. The model's link label (`"label"`) is not state and is
  never compared.
  """

  import ExUnit.Assertions

  @key __MODULE__

  @doc "The committed sequences file, decoded."
  def sequences(path), do: path |> File.read!() |> Jason.decode!()

  @doc "Starts a sequence: its steps, numbered from 0."
  def start(steps) do
    Process.put(@key, %{
      steps: Enum.with_index(steps),
      compared: 0,
      unsettled: 0,
      total: length(steps)
    })
  end

  @doc "The next step and its number, or nil at the end. Does not compare it."
  def next do
    case Process.get(@key) do
      %{steps: [step | rest]} = s ->
        Process.put(@key, %{s | steps: rest})
        step

      _ ->
        nil
    end
  end

  @doc "The steps not yet taken, without taking them."
  def peek, do: Process.get(@key).steps

  @doc "The model's state without its link label."
  def expected(state), do: Map.delete(state, "label")

  @doc "Asserts the code's state equals the model's after `step` (number `n`)."
  def compare!(got, {step, n}, context \\ "") do
    want = expected(step["state"])

    assert got == want,
           "#{context}step #{n} #{step["action"]}(#{inspect(step["args"])}): " <>
             "code #{inspect(got)}, model #{inspect(want)}"

    Process.put(@key, Map.update!(Process.get(@key), :compared, &(&1 + 1)))
    :ok
  end

  @doc "Records a step whose effect the sequence ended before the code could show."
  def unsettled do
    Process.put(@key, Map.update!(Process.get(@key), :unsettled, &(&1 + 1)))
    :ok
  end

  @doc "Asserts every step of the sequence was taken and compared, but at most one unsettled."
  def complete!(context \\ "") do
    s = Process.get(@key)
    assert s.steps == [], "#{context}#{length(s.steps)} steps were never taken"
    assert s.unsettled <= 1, "#{context}#{s.unsettled} steps unsettled"

    assert s.compared + s.unsettled == s.total,
           "#{context}#{s.compared} of #{s.total} steps compared, #{s.unsettled} unsettled"

    s.compared
  end
end
