defmodule ProofBankCore.ApprovalsTest do
  use ExUnit.Case, async: true

  alias ProofBankCore.{Approvals, DomainSpec}
  alias ProofBankCore.DomainSpec.{Conformance, Lean, Text}

  @root Path.expand("..", __DIR__)
  @spec_dir Path.join(@root, "priv/spec")
  @lean Path.expand("../../formal/lean/BizKitSpecificationApprovalsV1.lean", @root)
  @chapter "ch"
  @owner %{role: "governance", key_id: "owner", pubkey: "owner-pub"}

  setup_all do
    {:ok, rules} = @spec_dir |> Path.join("approvals.json") |> File.read!() |> DomainSpec.parse()

    {:ok, bakery} =
      "fixtures/bakery.json" |> Path.expand(__DIR__) |> File.read!() |> DomainSpec.parse()

    %{rules: rules, bakery: bakery}
  end

  # -- the rules, from their own document ----------------------------------------------

  test "approvals keep the rules written for them", %{rules: rules, bakery: bakery} do
    impl = %{
      init: %{ledger: Approvals.init(), named: %{}},
      step: &step(&1, &2, bakery),
      read: &read/1
    }

    assert {:ok, %{requests: 24_000}} = Conformance.check(rules, impl, histories: 600)
  end

  unless File.exists?(@lean), do: @tag(skip: "the Lean sources are not beside this app")

  test "what is read and what is proved were made from that document", %{rules: rules} do
    assert File.read!(Path.join(@spec_dir, "approvals.md")) == Text.render(rules)
    assert File.read!(@lean) == Lean.render(rules, "BizKitSpecificationApprovalsV1")
  end

  # -- documents ------------------------------------------------------------------------

  test "only a well-formed document in its one spelling is proposed", %{bakery: bakery} do
    json = DomainSpec.canonical(bakery)

    refused = fn document ->
      append(%{}, [{"SpecificationProposedV1", %{"tenant_id" => "t", "document" => document}}])
    end

    assert {:ok, _} = refused.(json)
    assert {:error, :specification_not_canonical} = refused.(json <> "\n")
    assert {:error, {:malformed_specification, _, _}} = refused.("{}")
    assert {:error, {:malformed_specification, _, _}} = refused.("not json")

    long = DomainSpec.canonical(%{bakery | "purpose" => String.duplicate("a", 65_536)})
    assert {:error, :specification_too_large} = refused.(long)
  end

  test "an admitted document is read again without being judged again" do
    # As if a later parser had stopped accepting it.
    old = ~s({"id":"old","revision":1})
    env = envelope(@owner, {"SpecificationProposedV1", %{"tenant_id" => "t", "document" => old}})
    assert {:error, {:malformed_specification, _, _}} = Approvals.check(env, view(%{}))

    assert [{_, %{spec_id: "old"}}] =
             Approvals.fold(env, view(%{})) |> Approvals.texts(@chapter, "t") |> Enum.to_list()
  end

  test "only a declared governance key, by name and by key, signs", %{bakery: bakery} do
    for signer <- [%{@owner | pubkey: "other-pub"}, %{@owner | key_id: "other"}] do
      assert {:error, :specification_governance_not_declared} =
               append(%{}, [Approvals.propose("t", bakery)], signer)
    end
  end

  # -- decisions -----------------------------------------------------------------

  test "an approval stands until revoked", %{bakery: bakery} do
    digest = DomainSpec.digest(bakery)
    {:ok, state} = append(%{}, [Approvals.propose("t", bakery)])
    assert {:error, {:specification_is, :PROPOSED}} = approved(state, digest)

    {:ok, [_] = commands} = Approvals.commands(state, @chapter, "t", digest, "approve")
    {:ok, state} = append(state, commands)
    assert {:ok, ^bakery} = approved(state, digest)
    assert {:error, :unknown_specification} = Approvals.approved(state, @chapter, "other", digest)
    assert {:error, :unknown_specification} = Approvals.approved(state, "other", "t", digest)

    {:ok, state} = append(state, [Approvals.decide("t", digest, "revoke", 1)])
    assert {:error, {:specification_is, :REVOKED}} = approved(state, digest)

    assert {:error, :specification_already_proposed} =
             append(state, [Approvals.propose("t", bakery)])
  end

  test "a new revision replaces the approved one in one batch", %{bakery: bakery} do
    next = Map.update!(bakery, "revision", &(&1 + 1))
    [old, new] = Enum.map([bakery, next], &DomainSpec.digest/1)

    {:ok, state} =
      append(%{}, [
        Approvals.propose("t", bakery),
        Approvals.decide("t", old, "approve", 0),
        Approvals.propose("t", next)
      ])

    {:ok, [{_, %{"digest" => ^old, "action" => "revoke"}}, approve] = commands} =
      Approvals.commands(state, @chapter, "t", new, "approve")

    assert {:error, :another_revision_approved} = append(state, [approve])
    assert {:ok, state} = append(state, commands)
    assert {:error, {:specification_is, :REVOKED}} = approved(state, old)
    assert {:ok, ^next} = approved(state, new)
  end

  test "a stale review approves nothing", %{bakery: bakery} do
    digest = DomainSpec.digest(bakery)
    {:ok, state} = append(%{}, [Approvals.propose("t", bakery)])
    {:ok, commands} = Approvals.commands(state, @chapter, "t", digest, "approve")
    {:ok, state} = append(state, [Approvals.decide("t", digest, "reject", 0)])

    assert {:error, :stale_version} = append(state, commands)

    assert {:error, {:specification_is, :REJECTED}} =
             Approvals.commands(state, @chapter, "t", digest, "approve")
  end

  defp approved(state, digest), do: Approvals.approved(state, @chapter, "t", digest)

  defp append(state, commands, signer \\ @owner) do
    Enum.reduce_while(commands, {:ok, state}, fn command, {:ok, state} ->
      env = envelope(signer, command)

      case Approvals.check(env, view(state)) do
        :ok -> {:cont, {:ok, Approvals.fold(env, view(state))}}
        refusal -> {:halt, refusal}
      end
    end)
  end

  defp envelope(signer, {type, payload}),
    do: %{type: type, chapter_id: @chapter, signers: [signer], payload: payload}

  defp view(state, owner \\ @owner),
    do: %{
      role_keys: %{{@chapter, "governance"} => %{owner.key_id => owner.pubkey}},
      specifications: state
    }

  # -- the document's requests as the ledger's events -------------------------------------
  #
  # The rules treat a digest as a name. Here it is the hash of a text, so a name stands
  # for the text admitted under it, and the same name proposed again is the same text again.

  defp step(%{ledger: ledger, named: named} = state, request, bakery) do
    with {:ok, command, document} <- command(request, named, bakery) do
      # Being governance is having signed with a key the chapter declared; anyone else
      # here claims a declared key's name with a key of their own.
      owner =
        if "governance" in request.actor.roles,
          do: request.actor,
          else: %{request.actor | pubkey: "declared-pub"}

      env = envelope(Map.take(request.actor, [:key_id, :pubkey]), command)

      with :ok <- Approvals.check(env, view(ledger, owner)) do
        name = {request.fields["tenant_id"], request.fields["digest"]}
        named = if document, do: Map.put(named, name, document), else: named
        {:ok, %{state | ledger: Approvals.fold(env, view(ledger, owner)), named: named}}
      end
    end
  end

  defp command(%{action: "propose", fields: f, version: nil}, named, bakery)
       when map_size(f) == 4 and is_map_key(f, "spec_id") and is_map_key(f, "revision") do
    <<number>> = f["revision"]

    spec =
      named[{f["tenant_id"], f["digest"]}] ||
        %{bakery | "id" => f["spec_id"], "revision" => number, "title" => f["digest"]}

    {:ok, Approvals.propose(f["tenant_id"], spec), spec}
  end

  defp command(%{action: action, fields: f, version: version}, named, _)
       when map_size(f) == 2 and is_integer(version) do
    spec = named[{f["tenant_id"], f["digest"]}]
    digest = if spec, do: DomainSpec.digest(spec), else: "none"
    {:ok, Approvals.decide(f["tenant_id"], digest, action, version), nil}
  end

  defp command(_, _, _), do: {:error, :no_such_event}

  defp read(%{ledger: ledger, named: named}) do
    records =
      for {{tenant, name}, spec} <- named, into: %{} do
        record = Approvals.texts(ledger, @chapter, tenant)[DomainSpec.digest(spec)]

        fields = %{
          "tenant_id" => tenant,
          "digest" => name,
          "spec_id" => record.spec_id,
          "revision" => <<record.revision>>
        }

        {[tenant, name],
         %{fields: fields, status: Atom.to_string(record.status), version: record.version}}
      end

    %{"specification" => records}
  end
end
