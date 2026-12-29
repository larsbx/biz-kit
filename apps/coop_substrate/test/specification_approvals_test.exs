defmodule CoopSubstrate.SpecificationApprovalsTest do
  @moduledoc """
  Approvals of written specifications on the common append path
  (ProofBankCore.Approvals): signed on the person's device, admitted by the single
  appender, and rebuilt from the ledger alone.
  """
  use CoopSubstrate.LogCase, async: false

  alias CoopSubstrate.{Commands, Crypto, Log}
  alias ProofBankCore.{Approvals, DomainSpec}

  @chapter "chapter-genesis"
  @tenant "tenant-1"

  setup do
    gov = new_member("governance")
    declare(gov, gov)

    {:ok, spec} =
      "../../dispatch_core/priv/spec/assignments.json"
      |> Path.expand(__DIR__)
      |> File.read!()
      |> DomainSpec.parse()

    %{gov: gov, spec: spec, digest: DomainSpec.digest(spec)}
  end

  defp declare(by, member) do
    {:ok, _} =
      Log.append(
        signed_event(by, "RoleKeyDeclared", %{
          "role" => "governance",
          "key_id" => member.signer.key_id,
          "pubkey" => {:bytes, member.signer.pubkey}
        })
      )
  end

  # As a host does: prepared for a key, signed where the key is, submitted.
  defp sign(gov, commands) do
    {:ok, signer} = Commands.governance_signer(@chapter, gov.signer.key_id)

    with {:ok, held} <- Commands.hold_batch(:person, @chapter, commands, signer) do
      signatures = for c <- held.commands, do: Crypto.sign(c.signing_bytes, gov.seed)
      Commands.submit_batch(:person, held.id, signatures)
    end
  end

  defp decision(digest, action) do
    {:ok, commands} =
      Approvals.commands(Log.gate().specifications, @chapter, @tenant, digest, action)

    commands
  end

  defp approved(digest),
    do: Approvals.approved(Log.gate().specifications, @chapter, @tenant, digest)

  test "a signed approval stands after a restart, until it is revoked", ctx do
    %{gov: gov, spec: spec, digest: digest} = ctx
    {:ok, _} = sign(gov, [Approvals.propose(@tenant, spec)])
    assert {:error, {:specification_is, :PROPOSED}} = approved(digest)

    {:ok, [event]} = sign(gov, decision(digest, "approve"))
    assert event.payload["digest"] == digest
    assert [%{key_id: key_id}] = event.signers
    assert key_id == gov.signer.key_id

    before = Log.gate().specifications
    restart_log()
    assert Log.gate().specifications == before
    assert {:ok, ^spec} = approved(digest)

    {:ok, _} = sign(gov, decision(digest, "revoke"))
    assert {:error, {:specification_is, :REVOKED}} = approved(digest)
  end

  test "a new revision and the end of the old one are one batch", ctx do
    %{gov: gov, spec: spec, digest: old} = ctx
    next = %{spec | "revision" => 2}
    new = DomainSpec.digest(next)
    {:ok, _} = sign(gov, [Approvals.propose(@tenant, spec)])
    {:ok, _} = sign(gov, decision(old, "approve"))
    {:ok, _} = sign(gov, [Approvals.propose(@tenant, next)])

    [revoke, approve] = decision(new, "approve")
    head = Log.head()
    # The second is refused, so the first is not written either.
    stale = put_in(approve, [Access.elem(1), "expected_version"], 7)

    assert {:error, {:reject, 1, :stale_version}} =
             Log.append(for {type, p} <- [revoke, stale], do: signed_event(gov, type, p))

    assert Log.head() == head
    assert {:ok, ^spec} = approved(old)

    {:ok, [_, _]} = sign(gov, [revoke, approve])
    assert {:error, {:specification_is, :REVOKED}} = approved(old)
    assert {:ok, ^next} = approved(new)
  end

  test "of two decisions on one proposal exactly one is admitted", ctx do
    %{gov: gov, spec: spec, digest: digest} = ctx
    {:ok, _} = sign(gov, [Approvals.propose(@tenant, spec)])

    results =
      for action <- ~w(approve reject approve reject) do
        {type, payload} = Approvals.decide(@tenant, digest, action, 0)
        Task.async(fn -> Log.append(signed_event(gov, type, payload)) end)
      end
      |> Task.await_many()

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, {:reject, 0, :stale_version}}, &1)) == 3
  end

  test "a key that is not governance's, or no longer, decides nothing", ctx do
    %{gov: gov, spec: spec, digest: digest} = ctx
    second = new_member("governance")
    declare(gov, second)
    {:ok, _} = sign(gov, [Approvals.propose(@tenant, spec)])
    [{type, payload}] = decision(digest, "approve")

    {:ok, _} =
      Log.append(
        signed_event(gov, "RoleKeyRevoked", %{
          "role" => "governance",
          "key_id" => second.signer.key_id
        })
      )

    head = Log.head()
    stranger = new_member("governance")

    for member <- [second, stranger],
        do: assert({:error, _} = Log.append(signed_event(member, type, payload)))

    assert Log.head() == head
    assert {:error, {:specification_is, :PROPOSED}} = approved(digest)
  end
end
