defmodule FormalVectors.Adapter do
  @moduledoc """
  The hand-written, trusted half of a conformance link (formal_layer §1.3): it builds and
  reads, and never decides a verdict. `gamma` only constructs an envelope; `alpha_event`
  and `alpha` only read (`Map.fetch!`, so an unmapped value crashes); `rho` names the
  code's result, mapping anything it does not model to `["unexpected" | _]`; `judge` and
  `fold` are the code's functions, called verbatim; `pi` drops a model line's ghosts
  (`nil` for a ghost line). `types` is the code's type inventory, and `frame_types` the
  envelope type `gamma` builds for each frame event `frame <f>`, the f-th.
  """
  @callback setup(ctx :: map) :: map
  @callback genesis(init :: String.t(), instance :: String.t(), ctx :: map) :: term
  @callback gamma(event :: [String.t()], gate :: term, index :: term, ctx :: map) :: term
  @callback alpha_event(envelope :: term, gate :: term, ctx :: map) :: [String.t()]
  @callback judge(envelope :: term, gate :: term) :: :ok | {:error, term}
  @callback rho(result :: :ok | {:error, term}, envelope :: term, gate :: term) :: [String.t()]
  @callback fold(envelope :: term, gate :: term) :: term
  @callback alpha(gate :: term, ctx :: map) :: MapSet.t()
  @callback pi(line :: [String.t()]) :: [String.t()] | nil
  @callback types() :: [String.t()]
  @callback frame_types() :: [String.t()]
end

defmodule FormalVectors do
  @moduledoc """
  Reads a `biz-kit.vectors.v2` file (formal/vectors/README.md) and replays it through an
  adapter against the real code. Canonical copy: formal/vectors/formal_vectors.ex; every
  app that replays vectors holds a byte-identical copy (sync_reader.sh). No dependencies.

  `require FormalVectors` and `FormalVectors.replay(path, adapter)` in an ExUnit case make
  one test per vector. The driver owns every check, tagged in its failure message:

    * `[SEC]`  α_ev(γ(e)) = e, at every step and probe;
    * `[VC_T]` at a fenced step, ρ of the code's verdict is the model's verdict, never
      `unexpected`, and the code admits exactly when the model does (FD);
    * `[ST]`   α of the gate equals π of the model state at genesis and after every step;
      the model states are the final state with the steps' deltas undone;
    * `[VC_P]` at a probed state, ρ of the code's verdict on every alphabet event;
    * `[FR]`   the code admits a frame event (verdict `frame`), and its fold leaves α unchanged:
      a frame type folds into the gate, so a refused one would leave FR nothing to check.

  An unfenced step (`pre`, or a control vector) folds when the model's verdict is `ok`:
  there is no unfenced judge in the code to ask. TY is the receipt's `types_sha256`.
  """

  @frame ["frame"]
  @ok ["ok"]

  def read!(path), do: path |> File.read!() |> parse!()

  @doc "The header, codes and vectors of a file's text; ArgumentError on anything else."
  def parse!(text) do
    obligation =
      case Regex.run(~r/\A# biz-kit\.vectors\.v2 obligation=(\S+)/, text) do
        [_, obligation] -> obligation
        nil -> fail!("the file does not start with # biz-kit.vectors.v2 obligation=<id>")
      end

    {alpha, rest} = text |> tokenize!() |> Enum.split_while(&match?(["alpha", _ | _], &1))
    {codes, body} = Enum.split_while(rest, &match?(["code", _ | _], &1))
    codes = for ["code", code | verdict] <- codes, do: {code, verdict}

    unless length(Enum.uniq_by(codes, &elem(&1, 0))) == length(codes),
      do: fail!("two classes share a code")

    case body |> blocks([], []) |> Enum.map(&vector!/1) do
      [] ->
        fail!("the file holds no vector")

      vectors ->
        %{
          obligation: obligation,
          alphabet: Enum.group_by(alpha, &Enum.at(&1, 1), &Enum.drop(&1, 2)),
          classes: codes,
          codes: Map.new(codes),
          vectors: vectors
        }
    end
  end

  defp fail!(message), do: raise(ArgumentError, message)

  # The Lean tokenizer's rules (BizKitVectors.tokenize): a final newline, single spaces.
  defp tokenize!(text) do
    unless String.ends_with?(text, "\n"), do: fail!("the file does not end with a newline")

    text
    |> String.split("\n")
    |> Enum.drop(-1)
    |> Enum.with_index(1)
    |> Enum.reject(fn {line, _} -> String.starts_with?(line, "#") end)
    |> Enum.map(fn {line, n} ->
      tokens = String.split(line, " ")

      if Enum.any?(tokens, &(&1 == "" or String.contains?(&1, ["\t", "\r"]))),
        do: fail!("line #{n} is not single-space-separated tokens"),
        else: tokens
    end)
  end

  defp blocks([], [], acc), do: Enum.reverse(acc)
  defp blocks([], _open, _acc), do: fail!("the last vector is not closed by end")
  defp blocks([["end"] | lines], open, acc), do: blocks(lines, [], [Enum.reverse(open) | acc])

  defp blocks([["end" | _] = line | _], _open, _acc),
    do: fail!("not an end line: #{Enum.join(line, " ")}")

  defp blocks([line | lines], open, acc), do: blocks(lines, [line | open], acc)

  defp vector!([["vector", id, mode, init, instance] | body])
       when mode in ["guarded", "control"] do
    case Enum.split_while(body, &(hd(&1) != "inv")) do
      {lines, [["inv" | inv] | state]} ->
        %{
          id: id,
          mode: mode,
          init: init,
          instance: instance,
          steps: steps!(lines),
          inv: inv,
          state: state
        }

      _ ->
        fail!("vector #{id} has no inv line")
    end
  end

  defp vector!([]), do: fail!("an empty vector block")
  defp vector!([line | _]), do: fail!("not a vector line: #{Enum.join(line, " ")}")

  # A `step` or `pre` record owns the `+`, `-` and `probe` lines after it (BizKitVectors.record).
  defp steps!([]), do: []

  defp steps!([[kind | tokens] | lines]) when kind in ["step", "pre"] do
    {notes, rest} = Enum.split_while(lines, &(hd(&1) in ["+", "-", "probe"]))
    [record!(kind, tokens, notes) | steps!(rest)]
  end

  defp steps!([line | _]), do: fail!("unexpected record: #{Enum.join(line, " ")}")

  defp record!(kind, tokens, notes) do
    tails = fn mark -> for [^mark | line] <- notes, do: line end

    case Enum.split_while(tokens, &(&1 != "=>")) do
      {event, ["=>" | verdict]} ->
        %{fenced: kind == "step", event: event, verdict: verdict}
        |> Map.merge(%{added: tails.("+"), removed: tails.("-"), probes: tails.("probe")})

      _ ->
        fail!("a #{kind} record without =>: #{Enum.join(tokens, " ")}")
    end
  end

  @doc "One ExUnit test per vector of `path`, replayed through `adapter` (an `Adapter`)."
  defmacro replay(path, adapter) do
    quote bind_quoted: [path: path, adapter: adapter] do
      @external_resource path
      file = FormalVectors.read!(path)
      @formal_vectors_path path
      @formal_vectors_adapter adapter
      @formal_vectors_header Map.delete(file, :vectors)
      def __formal_vectors_header__, do: @formal_vectors_header

      setup_all do
        FormalVectors.arm_receipt(@formal_vectors_path, @formal_vectors_adapter)
        @formal_vectors_adapter.setup(%{})
      end

      for vector <- file.vectors do
        @formal_vector vector
        test "vector #{vector.id} (#{vector.mode} #{vector.init} #{vector.instance})", ctx do
          FormalVectors.check!(
            @formal_vector,
            __formal_vectors_header__(),
            @formal_vectors_adapter,
            ctx
          )
        end
      end
    end
  end

  @doc "Replays one vector; raises an `ExUnit.AssertionError` tagged with the failed check."
  def check!(vector, file, adapter, ctx) do
    [initial | states] = model_states(vector)
    gate = adapter.genesis(vector.init, vector.instance, ctx)
    observe!(adapter, gate, initial, ctx, {vector, 0, ["genesis"]})

    vector.steps
    |> Enum.zip(states)
    |> Enum.with_index(1)
    |> Enum.reduce(gate, fn {{step, state}, i}, gate ->
      at = {vector, i, step.event}
      gate = step!(adapter, gate, step, vector.mode == "guarded" and step.fenced, ctx, at)
      observe!(adapter, gate, state, ctx, at)
      Enum.each(step.probes, &probe!(adapter, gate, &1, file, ctx, at))
      gate
    end)

    :ok
  end

  # σ₀ … σₙ: the final state, each step's delta undone from the last step back.
  defp model_states(vector) do
    final = MapSet.new(vector.state)

    vector.steps
    |> Enum.reverse()
    |> Enum.scan(final, fn step, later ->
      later |> MapSet.difference(MapSet.new(step.added)) |> MapSet.union(MapSet.new(step.removed))
    end)
    |> Enum.reverse()
    |> Kernel.++([final])
  end

  defp step!(adapter, gate, step, fenced, ctx, at) do
    envelope = adapter.gamma(step.event, gate, elem(at, 1), ctx)
    section!(adapter, envelope, gate, step.event, ctx, at)

    cond do
      step.verdict == @frame ->
        result = adapter.judge(envelope, gate)

        assert!(result == :ok, "FR", at, fn ->
          "the code refuses a frame event: #{inspect(result)}"
        end)

        folded = adapter.fold(envelope, gate)
        unchanged = adapter.alpha(folded, ctx) == adapter.alpha(gate, ctx)
        assert!(unchanged, "FR", at, fn -> "a frame event changed the observable state" end)
        folded

      fenced ->
        result = adapter.judge(envelope, gate)
        verdict!(adapter.rho(result, envelope, gate), step.verdict, "VC_T", at)
        admitted = result == :ok

        assert!(admitted == (step.verdict == @ok), "VC_T", at, fn ->
          "FD: the code #{if admitted, do: "admits", else: "refuses"} where the model's verdict is " <>
            Enum.join(step.verdict, " ")
        end)

        if admitted, do: adapter.fold(envelope, gate), else: gate

      step.verdict == @ok ->
        adapter.fold(envelope, gate)

      true ->
        gate
    end
  end

  defp section!(adapter, envelope, gate, event, ctx, at) do
    read = adapter.alpha_event(envelope, gate, ctx)

    assert!(read == event, "SEC", at, fn ->
      "the adapter reads the envelope back as #{Enum.join(read, " ")}"
    end)
  end

  defp verdict!(got, expected, tag, at) do
    assert!(got == expected and not match?(["unexpected" | _], got), tag, at, fn ->
      "the model's verdict is #{Enum.join(expected, " ")}, the code's is #{Enum.join(got, " ")}"
    end)
  end

  defp observe!(adapter, gate, state, ctx, at) do
    code = adapter.alpha(gate, ctx)
    model = state |> Enum.map(&adapter.pi/1) |> Enum.reject(&is_nil/1) |> MapSet.new()

    assert!(code == model, "ST", at, fn ->
      lines = &Enum.map_join(&1, ", ", fn line -> Enum.join(line, " ") end)
      {lacks, adds} = {MapSet.difference(model, code), MapSet.difference(code, model)}
      "the code's state lacks [#{lines.(lacks)}] and adds [#{lines.(adds)}]"
    end)
  end

  defp probe!(adapter, gate, codes, file, ctx, {vector, i, _} = at) do
    events = Map.fetch!(file.alphabet, vector.instance)

    assert!(length(codes) == length(events), "VC_P", at, fn ->
      "the probe has #{length(codes)} codes for #{length(events)} events"
    end)

    events
    |> Enum.zip(codes)
    |> Enum.with_index()
    |> Enum.each(fn {{event, code}, j} ->
      probed = {vector, i, event}
      envelope = adapter.gamma(event, gate, {:probe, i, j}, ctx)
      section!(adapter, envelope, gate, event, ctx, probed)

      case Map.fetch!(file.codes, code) do
        @frame ->
          :ok

        expected ->
          verdict!(
            adapter.rho(adapter.judge(envelope, gate), envelope, gate),
            expected,
            "VC_P",
            probed
          )
      end
    end)
  end

  defp assert!(true, _tag, _at, _message), do: :ok

  defp assert!(false, tag, {vector, i, event}, message) do
    where = "vector #{vector.id} step #{i} (#{Enum.join(event, " ")})"
    raise ExUnit.AssertionError, message: "[#{tag}] #{where}: #{message.()}"
  end

  @doc """
  Arms the receipt for the formal conformance job: with `BIZKIT_FORMAL_RECEIPTS` set, it is
  written there when the suite ends with every test run and passed (a failed `setup_all`
  counts as failures). `BIZKIT_FORMAL=1` without that directory is a configuration error.
  """
  def arm_receipt(path, adapter) do
    case {System.get_env("BIZKIT_FORMAL"), System.get_env("BIZKIT_FORMAL_RECEIPTS")} do
      {_, dir} when dir not in [nil, ""] ->
        ExUnit.after_suite(fn result ->
          if receipt_due?(result), do: write_receipt(path, adapter, dir)
        end)

      {"1", _} ->
        raise ArgumentError,
              "BIZKIT_FORMAL=1 needs BIZKIT_FORMAL_RECEIPTS, the directory receipts go to"

      _ ->
        :ok
    end
  end

  @doc "Whether a suite's result earns a receipt: tests ran, and none failed, was skipped or excluded."
  def receipt_due?(result) do
    result.total > 0 and
      Enum.all?([:failures, :skipped, :excluded], &(Map.fetch!(result, &1) == 0))
  end

  @doc "Writes `receipt(path, adapter)` to `<dir>/<obligation>.tsv`."
  def write_receipt(path, adapter, dir) do
    text = receipt(path, adapter)
    File.write!(Path.join(dir, read!(path).obligation <> ".tsv"), text)
    text
  end

  @doc """
  The receipt of `path`, as tab-separated `key value` lines: the obligation, the commit, the
  file's sha256, its vectors, steps and probe states, each verdict class's count on fenced
  steps (`verdict <class> <count>`), the frame events, those of each of the adapter's
  `frame_types` in order (`frame_type <type> <count>`, `frame <f>` the f-th), and the sha256
  of the adapter's sorted type inventory joined by newlines (TY).
  """
  def receipt(path, adapter) do
    bytes = File.read!(path)
    file = parse!(bytes)
    steps = Enum.flat_map(file.vectors, & &1.steps)
    fenced = for v <- file.vectors, v.mode == "guarded", s <- v.steps, s.fenced, do: s.verdict
    frames = for s <- steps, s.verdict == @frame, do: s.event

    rows =
      [
        {"obligation", file.obligation},
        {"head", head()},
        {"vectors_sha256", sha256(bytes)},
        {"vectors", length(file.vectors)},
        {"steps", length(steps)},
        {"probe_states", steps |> Enum.map(&length(&1.probes)) |> Enum.sum()}
      ] ++
        for(
          {_code, verdict} <- file.classes,
          do: {"verdict\t" <> Enum.join(verdict, " "), Enum.count(fenced, &(&1 == verdict))}
        ) ++
        [{"frames", length(frames)}] ++
        for(
          {type, f} <- Enum.with_index(adapter.frame_types()),
          do: {"frame_type\t" <> type, Enum.count(frames, &(&1 == ["frame", "#{f}"]))}
        ) ++
        [{"types_sha256", adapter.types() |> Enum.sort() |> Enum.join("\n") |> sha256()}]

    Enum.map_join(rows, fn {key, value} -> "#{key}\t#{value}\n" end)
  end

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp head do
    with git when is_binary(git) <- System.find_executable("git"),
         {sha, 0} <- System.cmd(git, ["rev-parse", "HEAD"], stderr_to_stdout: true) do
      String.trim(sha)
    else
      _ ->
        System.get_env("GITHUB_SHA") ||
          raise(ArgumentError, "no commit: neither git rev-parse HEAD nor GITHUB_SHA")
    end
  end
end
