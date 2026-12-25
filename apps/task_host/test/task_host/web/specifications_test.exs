defmodule TaskHost.Web.SpecificationsTest do
  @moduledoc "Approving a written specification over HTTP, from the administrator's side."
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import TaskHost.LedgerFixtures

  alias CoopSubstrate.Governance.Client
  alias CoopSubstrate.Log
  alias ProofBankCore.{Approvals, DomainSpec}
  alias ProofBankCore.DomainSpec.Text
  alias TaskHost.Specifications

  @file_name Path.expand("../../../../dispatch_core/priv/spec/assignments.json", __DIR__)

  setup do
    w = world()
    json = File.read!(@file_name)
    {:ok, spec} = DomainSpec.parse(json)
    place = %{base: serve!(), chapter: w.chapter, tenant: tenant()}
    Map.merge(w, %{place: place, json: json, spec: spec, digest: DomainSpec.digest(spec)})
  end

  defp propose!(w, json) do
    {:ok, plan} = Specifications.propose(w.place, json)
    {:ok, %{"events" => [_]}} = Specifications.sign(w.place, plan, governance(w))
  end

  defp decide(w, digest, action) do
    with {:ok, state} <- Specifications.fetch(w.place, governance(w)),
         {:ok, plan} <- Specifications.decide(w.place, state, digest, action),
         do: {plan, Specifications.sign(w.place, plan, governance(w))}
  end

  defp approved(w, digest),
    do: Approvals.approved(Log.gate().specifications, w.chapter, tenant(), digest)

  test "what is read is what is approved, and the next revision replaces it", w do
    propose!(w, w.json)
    {plan, {:ok, %{"events" => [_]}}} = decide(w, w.digest, "approve")
    assert plan.text == Text.render(w.spec)
    assert plan.replaces == nil
    assert {:ok, spec} = approved(w, w.digest)
    assert spec == w.spec

    next = %{w.spec | "revision" => 2}
    propose!(w, DomainSpec.canonical(next))
    {plan, {:ok, %{"events" => [_, _]}}} = decide(w, DomainSpec.digest(next), "approve")
    assert plan.replaces.revision == 1
    assert {:error, {:specification_is, :REVOKED}} = approved(w, w.digest)
    assert {:ok, ^next} = approved(w, DomainSpec.digest(next))
  end

  test "only the chapter's governance lists or prepares", w do
    url = "#{w.place.base}/api/v1/chapters/#{w.chapter}/tenants/#{tenant()}/specifications"
    assert {:error, {401, _}} = Client.get(url)
    assert {:error, {401, _}} = Specifications.fetch(w.place, governance(world()))

    {:ok, plan} = Specifications.propose(w.place, w.json)
    assert {:error, {401, _}} = Specifications.sign(w.place, plan, governance(world()))
    assert {:ok, state} = Specifications.fetch(w.place, governance(w))
    assert Approvals.texts(state, w.chapter, tenant()) == %{}
  end

  test "the client signs nothing but what it showed", w do
    propose!(w, w.json)
    {:ok, state} = Specifications.fetch(w.place, governance(w))
    {:ok, approve} = Specifications.decide(w.place, state, w.digest, "approve")
    {:ok, reject} = Specifications.decide(w.place, state, w.digest, "reject")

    # A server that answers "approve" with the commands of another request.
    assert {:error, :not_what_was_shown} =
             Specifications.sign(w.place, %{approve | path: reject.path}, governance(w))

    assert {:error, {:specification_is, :PROPOSED}} = approved(w, w.digest)
  end

  test "refusals are named, and nothing is written", w do
    propose!(w, w.json)
    {:ok, state} = Specifications.fetch(w.place, governance(w))
    {:ok, approve} = Specifications.decide(w.place, state, w.digest, "approve")
    {_, {:ok, _}} = decide(w, w.digest, "reject")
    head = Log.head()

    assert {:error, {409, body}} = Specifications.sign(w.place, approve, governance(w))
    assert body =~ "specification_is"
    assert {:error, {:specification_is, :REJECTED}} = decide(w, w.digest, "approve")
    assert {:error, :unknown_specification} = decide(w, "none", "approve")

    {:ok, again} = Specifications.propose(w.place, w.json)
    assert {:error, {409, body}} = Specifications.sign(w.place, again, governance(w))
    assert body =~ "specification_already_proposed"

    broken = %{again | params: %{"document" => "{}"}}
    assert {:error, {400, body}} = Specifications.sign(w.place, broken, governance(w))
    assert body =~ "malformed_specification"
    assert Log.head() == head
  end

  test "mix specification shows the text and asks before signing", w do
    governance_keys!(w)
    at = ["--chapter", w.chapter, "--tenant", tenant(), "--server", w.place.base]

    run = fn words, input ->
      capture_io(input, fn -> Mix.Tasks.Specification.run(words ++ at) end)
    end

    assert run.(["list"], "") =~ "no specifications"
    assert run.(["propose", @file_name], "n\n") =~ "nothing was signed"
    assert run.(["propose", @file_name], "y\n") =~ "propose: 1 signed event(s)"

    shown = run.(["approve", w.digest], "y\n")
    assert shown =~ "The rules, in the owner's words"
    assert shown =~ "approve: 1 signed event(s)"
    assert run.(["list"], "") =~ "APPROVED  dispatch.assignments revision 1  #{w.digest}"

    assert_raise Mix.Error, ~r/specification_is/, fn ->
      run.(["approve", w.digest, "--yes"], "")
    end
  end
end
