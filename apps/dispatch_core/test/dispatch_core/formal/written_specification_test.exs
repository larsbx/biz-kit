defmodule DispatchCore.Formal.WrittenSpecificationTest do
  @moduledoc """
  `DispatchCore.Admission` against priv/spec/assignments.json, the document a person
  approves (docs/architecture/2026-12-22-domain-spec-v1.md). The histories are made from
  the document alone. The spec's machine lives in the sibling app proof_bank_core, so a
  copy of this app on its own skips the test, visibly.
  """
  use ExUnit.Case, async: true

  @moduletag :formal
  @sibling Path.expand("../../../../proof_bank_core", __DIR__)
  unless File.dir?(@sibling), do: @moduletag(skip: "proof_bank_core is not beside this app")

  alias DispatchCore.Admission
  alias ProofBankCore.DomainSpec
  alias ProofBankCore.DomainSpec.{Conformance, Lean, Text}

  @spec_dir Path.expand("../../../priv/spec", __DIR__)
  @lean Path.expand("../../../../../formal/lean/BizKitDispatchAssignmentsV1.lean", __DIR__)
  @chapter "ch"
  @grant "DispatchDispatcherGrantedV1"
  @planned "DispatchAssignmentPlannedV1"
  @transition "DispatchAssignmentTransitionV1"

  setup_all do
    {:ok, spec} =
      [@spec_dir, "assignments.json"] |> Path.join() |> File.read!() |> DomainSpec.parse()

    %{spec: spec}
  end

  test "the code admits, refuses and records what the document says", %{spec: spec} do
    impl = %{init: Admission.init(), step: &step/2, read: &read/1}
    assert {:ok, %{requests: 24_000}} = Conformance.check(spec, impl, histories: 600)
  end

  unless File.exists?(@lean), do: @tag(skip: "the Lean sources are not beside this app")

  test "what is read and what is proved were made from this document", %{spec: spec} do
    assert File.read!(Path.join(@spec_dir, "assignments.md")) == Text.render(spec)
    assert File.read!(@lean) == Lean.render(spec, "BizKitDispatchAssignmentsV1")
  end

  test "the release names this document, and every event names its tenant", %{spec: spec} do
    assert Admission.extension().specification == DomainSpec.digest(spec)

    # What the switch reads (ProofBankCore.Activations.enabled?/3).
    for {_, %{payload: %{required: required}}} <- Admission.event_types(),
        do: assert(required["tenant_id"] == :string)
  end

  test "switched off, an assignment can be ended and nothing begun" do
    ends =
      for action <- ~w(activate complete cancel), do: {action, winds_down?(@transition, action)}

    assert ends == [{"activate", false}, {"complete", true}, {"cancel", true}]
    refute winds_down?(@planned, "cancel")
    refute winds_down?(@grant, "cancel")
  end

  defp winds_down?(type, action),
    do: Admission.winds_down?(%{type: type, payload: %{"action" => action}})

  # -- a request as the ledger's event -----------------------------------------------

  defp step(state, request) do
    with {:ok, type, payload} <- event(request), :ok <- payload_ok(type, payload) do
      env = %{
        type: type,
        chapter_id: @chapter,
        signers: [signer(request.actor)],
        payload: payload
      }

      gate = %{role_keys: role_keys(request.actor), dispatch: state}
      with :ok <- Admission.check(env, gate), do: {:ok, Admission.fold(env, gate)}
    end
  end

  defp event(%{resource: "dispatcher", action: "grant", fields: f}),
    do: {:ok, @grant, Map.replace_lazy(f, "pubkey", &{:bytes, &1})}

  defp event(%{resource: "assignment", action: "plan", fields: f}), do: {:ok, @planned, f}

  defp event(%{resource: "assignment", action: action, fields: f, version: version}),
    do: {:ok, @transition, Map.merge(f, %{"action" => action, "expected_version" => version})}

  # No event asks for it.
  defp event(_), do: {:error, :no_such_event}

  # The substrate's part: a payload has the fields its type registers, and no others.
  defp payload_ok(type, payload) do
    %{required: required, optional: optional} = Admission.event_types()[type].payload
    names = Map.keys(payload)

    if Map.keys(required) -- names == [] and
         names -- Map.keys(Map.merge(required, optional)) == [],
       do: :ok,
       else: {:error, :payload}
  end

  defp signer(%{key_id: key_id, pubkey: pubkey}), do: %{key_id: key_id, pubkey: pubkey}

  # Being governance is having signed with a key the chapter declared.
  defp role_keys(%{roles: roles} = actor) do
    declared = if "governance" in roles, do: actor.pubkey, else: "governance-pub"
    %{{@chapter, "governance"} => %{"governance" => declared}}
  end

  # -- the code's state as the document's records --------------------------------------

  defp read(state) do
    dispatchers =
      for {{@chapter, tenant, key_id}, grant} <- state.dispatchers, into: %{} do
        fields = %{
          "tenant_id" => tenant,
          "key_id" => key_id,
          "dispatcher_id" => grant.dispatcher_id,
          "pubkey" => grant.pubkey
        }

        {[tenant, key_id], %{fields: fields, status: "GRANTED", version: 0}}
      end

    assignments =
      for {{@chapter, tenant}, _} <- state.tenants,
          {id, a} <- Admission.assignments(state, @chapter, tenant),
          into: %{} do
        held = for {kind, thing} <- a.holds, into: %{}, do: {"#{kind}_id", thing}

        fields =
          Map.merge(held, %{"tenant_id" => tenant, "assignment_id" => id, "load_id" => a.load})

        {[tenant, id], %{fields: fields, status: Atom.to_string(a.status), version: a.version}}
      end

    %{"dispatcher" => dispatchers, "assignment" => assignments}
  end
end
