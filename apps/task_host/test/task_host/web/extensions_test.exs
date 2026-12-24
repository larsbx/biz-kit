defmodule TaskHost.Web.ExtensionsTest do
  @moduledoc "Turning Dispatch on for a tenant over HTTP, from the administrator's side."
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import TaskHost.LedgerFixtures

  alias CoopSubstrate.Governance.Client
  alias CoopSubstrate.Log
  alias ProofBankCore.Activations
  alias TaskHost.{Extensions, Specifications}

  @file_name Path.expand("../../../../dispatch_core/priv/spec/assignments.json", __DIR__)

  setup do
    w = world()
    Map.put(w, :place, %{base: serve!(), chapter: w.chapter, tenant: tenant()})
  end

  defp approve!(w) do
    {:ok, plan} = Specifications.propose(w.place, File.read!(@file_name))
    {:ok, _} = Specifications.sign(w.place, plan, governance(w))
    specification!(w, "approve")
  end

  defp specification!(w, action) do
    {:ok, state} = Specifications.fetch(w.place, governance(w))
    digest = DispatchCore.Admission.extension().specification
    {:ok, plan} = Specifications.decide(w.place, state, digest, action)
    {:ok, _} = Specifications.sign(w.place, plan, governance(w))
  end

  defp decide(w, id, action) do
    with {:ok, seen} <- Extensions.fetch(w.place, governance(w)),
         {:ok, plan} <- Extensions.decide(w.place, seen, id, action),
         do: {plan, Extensions.sign(w.place, plan, governance(w))}
  end

  defp decided(w), do: Activations.all(Log.gate().extensions, w.chapter, tenant())

  test "what runs is enabled once its specification is approved, then disabled", w do
    assert {:error, :unknown_specification} = decide(w, "dispatch", "enable")
    approve!(w)

    {plan, {:ok, %{"events" => [_]}}} = decide(w, "dispatch", "enable")
    assert plan.text =~ "Enable dispatch 0.1.0"
    assert plan.text =~ "dispatch.assignments revision 1"
    release = DispatchCore.Admission.extension()
    assert %{"dispatch" => %{status: :ENABLED, release: ^release}} = decided(w)

    # A revoked text does not stop what runs, and does not get in the way of stopping it.
    specification!(w, "revoke")
    assert {_, {:ok, _}} = decide(w, "dispatch", "disable")
    assert %{"dispatch" => %{status: :DISABLED}} = decided(w)
    assert {:error, {:specification_is, :REVOKED}} = decide(w, "dispatch", "enable")
  end

  test "only the chapter's governance lists or prepares", w do
    url = "#{w.place.base}/api/v1/chapters/#{w.chapter}/tenants/#{tenant()}/extensions"
    assert {:error, {401, _}} = Client.get(url)
    assert {:error, {401, _}} = Client.get_signed(url, governance(world()))

    approve!(w)
    {:ok, seen} = Extensions.fetch(w.place, governance(w))
    {:ok, plan} = Extensions.decide(w.place, seen, "dispatch", "enable")
    assert {:error, {401, _}} = Extensions.sign(w.place, plan, governance(world()))
    assert decided(w) == %{}
  end

  test "the client signs nothing but what it showed", w do
    approve!(w)
    {_, {:ok, _}} = decide(w, "dispatch", "enable")
    {:ok, seen} = Extensions.fetch(w.place, governance(w))
    {:ok, plan} = Extensions.decide(w.place, seen, "dispatch", "disable")
    {type, payload} = plan.command

    # As if another version had been shown than the server asks to sign.
    shown = %{plan | command: {type, %{payload | "expected_version" => 7}}}
    assert {:error, :not_what_was_shown} = Extensions.sign(w.place, shown, governance(w))
    assert %{"dispatch" => %{status: :ENABLED}} = decided(w)
  end

  test "refusals are named, and nothing is written", w do
    approve!(w)
    {:ok, seen} = Extensions.fetch(w.place, governance(w))
    {:ok, enable} = Extensions.decide(w.place, seen, "dispatch", "enable")
    {:ok, _} = Extensions.sign(w.place, enable, governance(w))
    head = Log.head()

    for {path, status, reason} <- [
          {enable.path, 409, "extension_already_enabled"},
          {"/none/enable", 404, "unknown_extension"},
          {"/none/disable", 404, "unknown_extension"},
          {"/dispatch/explode", 400, "unknown_extension_action"}
        ] do
      assert {:error, {^status, body}} =
               Extensions.sign(w.place, %{enable | path: path}, governance(w))

      assert body =~ reason
    end

    assert Log.head() == head
  end

  test "mix extension lists, says what it does and asks before signing", w do
    governance_keys!(w)
    at = ["--chapter", w.chapter, "--tenant", tenant(), "--server", w.place.base]
    run = fn words, input -> capture_io(input, fn -> Mix.Tasks.Extension.run(words ++ at) end) end

    assert run.(["list"], "") =~ "ALWAYS ON  dispatch, running 0.1.0"
    approve!(w)
    assert run.(["enable", "dispatch"], "n\n") =~ "nothing was signed"
    assert decided(w) == %{}
    assert run.(["enable", "dispatch"], "y\n") =~ "enabled dispatch"
    assert run.(["list"], "") =~ "ALWAYS ON  dispatch, running 0.1.0, enabled 0.1.0"
    assert run.(["disable", "dispatch", "--yes"], "") =~ "disabled dispatch"

    assert_raise Mix.Error, ~r/extension_not_enabled/, fn ->
      run.(["disable", "dispatch", "--yes"], "")
    end
  end

  test "the list says what is on, off and gone", %{place: place} do
    r = %{id: "a", version: "1.0.0", specification: "d", requires: []}
    on = %{status: :ENABLED, version: 1, release: r}

    line = fn running, decided ->
      Extensions.list(place, %{
        running: running,
        decided: %{{place.chapter, place.tenant} => decided}
      })
    end

    switched = Map.put(r, :switched, true)
    assert line.([switched], %{"a" => on}) == ["ON  a, running 1.0.0, enabled 1.0.0"]
    assert line.([switched], %{}) == ["OFF  a, running 1.0.0"]

    assert line.([%{switched | version: "2.0.0"}], %{"a" => on}) ==
             ["OFF  a, running 2.0.0, enabled 1.0.0"]

    assert line.([switched], %{"a" => %{on | status: :DISABLED}}) ==
             ["OFF  a, running 1.0.0, disabled 1.0.0"]

    assert line.([], %{"a" => on}) == ["ABSENT  a, enabled 1.0.0"]
  end
end
