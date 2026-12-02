# The reader and driver over a toy adapter: `elixir formal/vectors/formal_vectors_test.exs`.
#
# toy.vec is the file `check.sh --self-test` proves BizKitVectorsSelfTest.toySpec
# computes; FormalVectorsTest.Toy (toy_adapter.exs) implements that toy fence as "code".
# The replayed vectors must pass, and each kind of disagreement must fail its own check.
Code.require_file("formal_vectors.ex", __DIR__)
Code.require_file("toy_adapter.exs", __DIR__)
ExUnit.start()

defmodule FormalVectorsTest do
  use ExUnit.Case, async: true

  require FormalVectors
  alias FormalVectorsTest.Toy

  @toy Path.expand("toy.vec", __DIR__)

  # The positive case: one generated test per vector of the kernel-checked file.
  FormalVectors.replay(@toy, Toy)

  defp toy(swaps \\ []) do
    text = File.read!(@toy)

    Enum.reduce(swaps, text, fn {old, new}, text ->
      [_, _] = String.split(text, old, parts: 2)
      String.replace(text, old, new)
    end)
    |> FormalVectors.parse!()
  end

  defp check(file, id, bug \\ nil) do
    vector = Enum.find(file.vectors, &(&1.id == id))
    FormalVectors.check!(vector, file, Toy, %{bug: bug})
  end

  defp refused(tag, fun), do: assert_raise(ExUnit.AssertionError, ~r/\A\s*\[#{tag}\] /, fun)

  test "the file is read as the kernel reads it" do
    file = toy()
    assert file.obligation == "self_test.toy"
    assert file.alphabet["T0"] |> hd() == ["claim", "k1", "h1"]
    assert file.codes["t"] == ["fence", "taken"]
    assert [%{id: "v0", mode: "guarded", init: "plain", instance: "T0"} | _] = file.vectors
    [step | _] = hd(file.vectors).steps
    assert %{fenced: true, event: ["claim", "k1", "h1"], verdict: ["ok"]} = step
    assert {step.added, step.removed, step.probes} == {[["b", "k1", "h1"]], [], [~w(o t o o o u)]}
  end

  test "a wrong verdict fails VC_T" do
    file = toy([{"step claim k1 h2 => fence taken\n", "step claim k1 h2 => ok\n"}])
    error = refused("VC_T", fn -> check(file, "v0") end)
    assert error.message =~ "vector v0 step 2 (claim k1 h2)"
  end

  test "a wrong delta fails ST" do
    file = toy([{"step claim k1 h1 => ok\n+ b k1 h1\n", "step claim k1 h1 => ok\n"}])
    error = refused("ST", fn -> check(file, "v0") end)
    assert error.message =~ "vector v0 step 0"
    refused("ST", fn -> check(toy([{"- b k2 h2\n", ""}]), "v2") end)
  end

  test "a wrong initial state fails ST at step 0" do
    file = toy([{"vector v1 control seeded T0\n", "vector v1 control plain T0\n"}])
    assert refused("ST", fn -> check(file, "v1") end).message =~ "step 0"
  end

  test "an event the adapter cannot read back fails SEC" do
    error = refused("SEC", fn -> check(toy(), "v1", :sec) end)
    assert error.message =~ "vector v1 step 1 (claim k1 h2)"
  end

  test "an unexpected verdict fails, even where the file expects it" do
    refused("VC_T", fn -> check(toy(), "v2", :unexpected) end)

    file = toy([{"step release k2 => ok\n", "step release k2 => unexpected {:error, :boom}\n"}])
    assert refused("VC_T", fn -> check(file, "v2", :unexpected) end).message =~ "unexpected"
  end

  test "a refusal by another rule of the same kind fails VC_T at a step and VC_P at a probe" do
    # The verdict is exact and rule-level (§1.5): the kind of refusal alone is not enough.
    # v2 refuses at step 3 with no probe before it; v0 probes that refusal after step 1.
    assert refused("VC_T", fn -> check(toy(), "v2", :rule) end).message =~
             "vector v2 step 3 (claim k2 h1): the model's verdict is fence taken, the code's is fence other"

    assert refused("VC_P", fn -> check(toy(), "v0", :rule) end).message =~
             "vector v0 step 1 (claim k1 h2): the model's verdict is fence taken, the code's is fence other"
  end

  test "the code must fold exactly when the model admits (FD, under VC_T)" do
    error = refused("VC_T", fn -> check(toy(), "v2", :fd) end)
    assert error.message =~ "FD"
  end

  test "a wrong probe fails VC_P" do
    file = toy([{"probe o t o o o u\n", "probe o o o o o u\n"}])
    assert refused("VC_P", fn -> check(file, "v0") end).message =~ "claim k1 h2"
  end

  test "a probe must hold one code per alphabet event" do
    file = toy([{"probe o t o o o u\n", "probe o t o o o\n"}])
    assert refused("VC_P", fn -> check(file, "v0") end).message =~ "5 codes for 6 events"
  end

  test "an alphabet event the adapter cannot read back fails SEC at the probe" do
    # v1 releases nothing; only its probe builds release envelopes.
    error = refused("SEC", fn -> check(toy(), "v1", :sec_release) end)
    assert error.message =~ "vector v1 step 1 (release k1)"
  end

  test "an unfenced step folds exactly when the model's verdict is ok" do
    # No unfenced judge exists in the code to ask, so the driver follows the model's verdict.
    step = fn kind, verdict, added ->
      %{
        fenced: kind == "step",
        event: ["claim", "k1", "h1"],
        verdict: verdict,
        added: added,
        removed: [],
        probes: []
      }
    end

    vector = fn mode, record, state ->
      %{
        id: "u0",
        mode: mode,
        init: "plain",
        instance: "T0",
        steps: [record],
        inv: ["true"],
        state: state
      }
    end

    for {mode, kind} <- [{"guarded", "pre"}, {"control", "step"}] do
      refusal = step.(kind, ["domain", "unbound"], [])
      assert FormalVectors.check!(vector.(mode, refusal, []), toy(), Toy, %{bug: nil}) == :ok

      admitted = step.(kind, ["ok"], [["b", "k1", "h1"]])
      state = [["b", "k1", "h1"]]
      assert FormalVectors.check!(vector.(mode, admitted, state), toy(), Toy, %{bug: nil}) == :ok

      refused("ST", fn ->
        FormalVectors.check!(vector.(mode, %{admitted | added: []}, []), toy(), Toy, %{bug: nil})
      end)
    end
  end

  test "a frame event must be admitted, and its fold must leave the observable state alone" do
    # FR holds at every frame event, fenced or not: a `pre` step and a control vector too.
    for {mode, kind} <- [{"guarded", "step"}, {"guarded", "pre"}, {"control", "step"}] do
      frame = %{
        fenced: kind == "step",
        event: ["note", "x"],
        verdict: ["frame"],
        added: [],
        removed: [],
        probes: []
      }

      vector = %{
        id: "f0",
        mode: mode,
        init: "plain",
        instance: "T0",
        steps: [frame],
        inv: ["true"],
        state: [["ghost", "kept"]]
      }

      assert FormalVectors.check!(vector, toy(), Toy, %{bug: nil}) == :ok
      refused("FR", fn -> FormalVectors.check!(vector, toy(), Toy, %{bug: :fr}) end)
      # A frame type folds into the gate: one the code refuses would make FR vacuous.
      error =
        refused("FR", fn -> FormalVectors.check!(vector, toy(), Toy, %{bug: :fr_refused}) end)

      assert error.message =~ "the code refuses a frame event: {:error, :refused}"
    end
  end

  test "a probe compares no verdict for an event coded frame, and still reads it back" do
    # At {k1 h1} the code refuses claim k1 h2, which this probe codes frame (VC_P skips it).
    file = toy()
    file = %{file | codes: Map.put(file.codes, "f", ["frame"])}

    claim = %{
      fenced: true,
      event: ["claim", "k1", "h1"],
      verdict: ["ok"],
      added: [["b", "k1", "h1"]],
      removed: [],
      probes: [~w(o f o o o u)]
    }

    vector = %{
      id: "p0",
      mode: "guarded",
      init: "plain",
      instance: "T0",
      steps: [claim],
      inv: ["true", "false"],
      state: [["b", "k1", "h1"]]
    }

    assert FormalVectors.check!(vector, file, Toy, %{bug: nil}) == :ok
    error = refused("SEC", fn -> FormalVectors.check!(vector, file, Toy, %{bug: :sec}) end)
    assert error.message =~ "vector p0 step 1 (claim k1 h2)"
  end

  test "text the Lean tokenizer would reject is rejected" do
    text = File.read!(@toy)

    tokens = "is not single-space-separated tokens"

    # Each fault sits where the records would otherwise parse: only the tokenizer rejects it.
    for {name, bad, message} <- [
          {:double_space,
           String.replace(text, "inv true true\nb k1 h2\n", "inv true true\nb k1  h2\n"), tokens},
          {:tab, String.replace(text, "inv true true\nb k1 h2\n", "inv true true\nb k1\th2\n"),
           tokens},
          {:carriage_return,
           String.replace(text, "inv true true\nb k1 h2\n", "inv true true\nb k1 h2\r\n"),
           tokens},
          {:blank_line, String.replace(text, "end\nvector v1", "end\n\nvector v1"), tokens},
          {:no_final_newline, String.trim_trailing(text, "\n"), "does not end with a newline"}
        ] do
      assert bad != text, "#{name}"
      assert_raise ArgumentError, ~r/#{message}/, fn -> FormalVectors.parse!(bad) end
    end
  end

  test "records outside the format are rejected" do
    text = File.read!(@toy)

    for bad <- [
          String.replace(
            text,
            "vector v0 guarded plain T0\n",
            "vector v0 guarded plain T0\n+ b k1 h1\n"
          ),
          String.replace(
            text,
            "step release k2 => domain unbound\n",
            "step release k2 => domain unbound\nnote x\n"
          ),
          String.replace(text, "step claim k1 h1 => ok\n", "step claim k1 h1 ok\n"),
          String.replace(
            text,
            "step claim k1 h2 => fence taken\n",
            "stop claim k1 h2 => fence taken\n"
          ),
          String.replace(text, "vector v0 guarded plain T0\n", "vector v0 fenced plain T0\n"),
          String.replace(text, "vector v0 guarded plain T0\n", "vector v0 guarded plain T0 x\n"),
          String.replace(text, "inv true false\nend\nvector v1", "end\nvector v1"),
          String.replace(text, "end\nvector v1 ", "end x\nvector v1 "),
          String.replace(text, "end\nvector v1 ", "end x y\nvector v1 "),
          String.replace(text, "code u domain unbound\n", "code t domain unbound\n"),
          String.replace(
            text,
            "# biz-kit.vectors.v2 obligation=self_test.toy",
            "# biz-kit.vectors.v2"
          ),
          "# a comment\n" <> text,
          String.replace(text, "end\n", "end\nend\n", global: false),
          text |> String.split("vector v0") |> hd(),
          String.trim_trailing(text, "end\n")
        ] do
      assert bad != text
      assert_raise ArgumentError, fn -> FormalVectors.parse!(bad) end
    end
  end

  test "the receipt counts what was replayed and names the bytes" do
    receipt = FormalVectors.receipt(@toy, Toy)
    rows = receipt |> String.split("\n", trim: true) |> Enum.map(&String.split(&1, "\t"))
    sha = :crypto.hash(:sha256, File.read!(@toy)) |> Base.encode16(case: :lower)
    types = :crypto.hash(:sha256, "claim\nrelease") |> Base.encode16(case: :lower)
    [["obligation", "self_test.toy"], ["head", head] | rest] = rows
    assert head =~ ~r/^[0-9a-f]{40}$/

    assert rest == [
             ["vectors_sha256", sha],
             ["vectors", "4"],
             ["steps", "13"],
             ["probe_states", "4"],
             ["verdict", "ok", "4"],
             ["verdict", "fence taken", "2"],
             ["verdict", "domain unbound", "1"],
             ["frames", "0"],
             ["types_sha256", types]
           ]
  end

  test "the receipt counts the frame events of each frame type, frame <f> the f-th" do
    dir =
      Path.join(System.tmp_dir!(), "formal-vectors-frames-#{System.unique_integer([:positive])}")

    path = Path.join(dir, "frames.vec")
    File.mkdir_p!(dir)

    File.write!(path, """
    # biz-kit.vectors.v2 obligation=self_test.frames spec=Frames
    code o ok
    vector v0 guarded plain I0
    step frame 0 => frame
    pre frame 1 => frame
    step frame 0 => frame
    step frame 2 => frame
    step claim k1 h1 => ok
    inv true
    end
    """)

    try do
      rows =
        FormalVectors.receipt(path, FormalVectorsTest.Framed) |> String.split("\n", trim: true)

      assert for(row <- rows, String.starts_with?(row, "frame"), do: String.split(row, "\t")) == [
               ["frames", "4"],
               ["frame_type", "menu", "2"],
               ["frame_type", "enrolled", "1"]
             ]
    after
      File.rm_rf!(dir)
    end
  end

  test "a receipt is due only when tests ran and none failed, was skipped or excluded" do
    passed = %{total: 3, failures: 0, skipped: 0, excluded: 0}
    assert FormalVectors.receipt_due?(passed)

    for faulty <- [
          %{passed | total: 0},
          %{passed | failures: 1},
          %{passed | skipped: 1},
          %{passed | excluded: 1}
        ],
        do: refute(FormalVectors.receipt_due?(faulty))
  end

  test "the receipt is written as <obligation>.tsv" do
    dir =
      Path.join(
        System.tmp_dir!(),
        "formal-vectors-receipts-#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(dir)

    try do
      receipt = FormalVectors.write_receipt(@toy, Toy, dir)
      assert receipt == FormalVectors.receipt(@toy, Toy)
      assert File.read!(Path.join(dir, "self_test.toy.tsv")) == receipt
    after
      File.rm_rf!(dir)
    end
  end

  test "a replayed suite writes its receipt when every vector passed, and only then" do
    # Each suite runs in a fresh `elixir`, so the after_suite hook arm_receipt/2 adds runs.
    dir =
      Path.join(System.tmp_dir!(), "formal-vectors-suites-#{System.unique_integer([:positive])}")

    failing = Path.join(dir, "failing.vec")
    File.mkdir_p!(dir)

    File.write!(
      failing,
      String.replace(File.read!(@toy), "claim k1 h2 => fence taken\n", "claim k1 h2 => ok\n")
    )

    try do
      for {vectors, passes} <- [{@toy, true}, {failing, false}] do
        receipts = Path.join(dir, "receipts_#{passes}")
        suite = Path.join(dir, "suite_#{passes}.exs")
        File.mkdir_p!(receipts)

        File.write!(suite, """
        Code.require_file(#{inspect(Path.expand("formal_vectors.ex", __DIR__))})
        Code.require_file(#{inspect(Path.expand("toy_adapter.exs", __DIR__))})
        ExUnit.start()

        defmodule FormalVectorsTest.Suite do
          use ExUnit.Case
          require FormalVectors
          FormalVectors.replay(#{inspect(vectors)}, FormalVectorsTest.Toy)
        end
        """)

        env = [{"BIZKIT_FORMAL", "1"}, {"BIZKIT_FORMAL_RECEIPTS", receipts}]
        {out, status} = System.cmd("elixir", [suite], env: env, stderr_to_stdout: true)
        receipt = File.read(Path.join(receipts, "self_test.toy.tsv"))

        expected =
          if passes,
            do: {true, {:ok, FormalVectors.receipt(@toy, Toy)}},
            else: {false, {:error, :enoent}}

        assert {status == 0, receipt} == expected, out
      end
    after
      File.rm_rf!(dir)
    end
  end
end

defmodule FormalVectorsTest.Framed do
  @moduledoc "The inventory of an adapter whose `frame 0` is a menu and `frame 1` an enrolment."
  def types, do: ["claim"]
  def frame_types, do: ["menu", "enrolled"]
end

defmodule FormalVectorsTest.Receipts do
  use ExUnit.Case, async: false

  @vars ~w(BIZKIT_FORMAL BIZKIT_FORMAL_RECEIPTS)

  test "BIZKIT_FORMAL=1 without a receipt directory is a configuration error" do
    saved = Map.new(@vars, &{&1, System.get_env(&1)})
    arm = fn -> FormalVectors.arm_receipt("toy.vec", FormalVectorsTest.Toy) end

    try do
      System.put_env("BIZKIT_FORMAL", "1")

      for dir <- [nil, ""] do
        if dir,
          do: System.put_env("BIZKIT_FORMAL_RECEIPTS", dir),
          else: System.delete_env("BIZKIT_FORMAL_RECEIPTS")

        assert_raise ArgumentError, ~r/needs BIZKIT_FORMAL_RECEIPTS/, arm
      end

      System.delete_env("BIZKIT_FORMAL")
      assert arm.() == :ok
    after
      for {var, value} <- saved,
          do: if(value, do: System.put_env(var, value), else: System.delete_env(var))
    end
  end
end
