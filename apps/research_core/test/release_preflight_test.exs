defmodule ResearchCore.ReleasePreflightTest do
  use ExUnit.Case, async: true

  alias ResearchCore.{Access, ReleasePreflight}

  @scope {"heritage", "archive", "fieldwork"}
  @digest <<7::256>>

  defp opened do
    {:ok, record} = Access.new_record(@scope, "interview1", ["n1", "n2"], "council")

    Enum.reduce(
      [{:narrator, "n1"}, {:narrator, "n2"}, {:community, "council"}],
      record,
      fn actor, state ->
        assert {:ok, next} =
                 Access.review(
                   state,
                   @scope,
                   actor,
                   :grant,
                   :transcript,
                   :research,
                   state.revision
                 )

        next
      end
    )
  end

  defp request(record) do
    %{
      scope: @scope,
      record_id: "interview1",
      requester_id: "archivist1",
      material: :transcript,
      audience: :research,
      expected_revision: record.revision,
      artifact_id: "receipt1",
      expected_digest: @digest
    }
  end

  defp observed(record) do
    %{
      head: 101,
      record_revision: record.revision,
      reader: %{
        scope: @scope,
        principal_id: "archivist1",
        material: :transcript,
        audience: :research,
        role: :researcher,
        active: true,
        observed_head: 101
      },
      policy: %{
        scope: @scope,
        record_id: "interview1",
        material: :transcript,
        audience: :research,
        approved: true,
        observed_head: 101,
        version: 1
      },
      artifact: %{
        scope: @scope,
        record_id: "interview1",
        artifact_id: "receipt1",
        material: :transcript,
        available: true,
        verified_digest: @digest,
        observed_head: 101
      }
    }
  end

  test "consent, reader, policy and custody must all match one source head" do
    record = opened()

    assert {:ok, :preflight_eligible} =
             ReleasePreflight.check(record, request(record), observed(record))
  end

  test "a sponsor is not automatically a permitted reader" do
    record = opened()
    context = observed(record)

    assert {:error, :invalid_release_observation} =
             ReleasePreflight.check(
               record,
               request(record),
               put_in(context, [:reader, :role], :sponsor)
             )

    assert {:error, :reader_not_authorized} =
             ReleasePreflight.check(
               record,
               request(record),
               put_in(context, [:reader, :principal_id], "sponsor")
             )
  end

  test "incomplete narrator or community consent denies release" do
    record = opened()

    {:ok, without_narrator} =
      Access.review(record, @scope, {:narrator, "n2"}, :revoke, :transcript, :research, 3)

    assert {:error, :consent_not_unanimous} =
             ReleasePreflight.check(
               without_narrator,
               request(without_narrator),
               observed(without_narrator)
             )

    {:ok, without_community} =
      Access.review(record, @scope, {:community, "council"}, :revoke, :transcript, :research, 3)

    assert {:error, :consent_not_unanimous} =
             ReleasePreflight.check(
               without_community,
               request(without_community),
               observed(without_community)
             )
  end

  test "an old record revision and a substituted project are refused" do
    record = opened()
    request = request(record)
    context = observed(record)

    assert {:error, :stale_record_revision} =
             ReleasePreflight.check(record, %{request | expected_revision: 2}, context)

    assert {:error, :stale_record_revision} =
             ReleasePreflight.check(record, request, %{context | record_revision: 2})

    assert {:error, :record_scope_mismatch} =
             ReleasePreflight.check(
               record,
               %{request | scope: {"heritage", "archive", "elsewhere"}},
               context
             )
  end

  test "mixed replay watermarks fail closed including after revocation" do
    record = opened()
    request = request(record)
    context = observed(record)

    for section <- [:reader, :policy, :artifact] do
      old = put_in(context, [section, :observed_head], 100)

      assert {:error, :mixed_source_watermark} =
               ReleasePreflight.check(record, request, old)
    end
  end

  test "policy approval is independent of consent and must be current" do
    record = opened()
    request = request(record)
    context = observed(record)

    for policy <- [
          %{context.policy | approved: false},
          %{context.policy | version: 0},
          %{context.policy | material: :audio},
          %{context.policy | audience: :public},
          %{context.policy | record_id: "other"}
        ] do
      assert {:error, :publication_policy_not_current} =
               ReleasePreflight.check(record, request, %{context | policy: policy})
    end
  end

  test "custody availability, exact object and digest are separately necessary" do
    record = opened()
    request = request(record)
    context = observed(record)

    for artifact <- [
          %{context.artifact | available: false},
          %{context.artifact | record_id: "other"},
          %{context.artifact | artifact_id: "other"},
          %{context.artifact | material: :excerpt},
          %{context.artifact | verified_digest: <<8::256>>}
        ] do
      assert {:error, :artifact_not_current} =
               ReleasePreflight.check(record, request, %{context | artifact: artifact})
    end
  end

  test "read role has no implicit permission for another material or audience" do
    record = opened()
    request = request(record)
    context = observed(record)

    assert {:error, :reader_not_authorized} =
             ReleasePreflight.check(
               record,
               %{request | audience: :public},
               context
             )

    assert {:error, :reader_not_authorized} =
             ReleasePreflight.check(
               record,
               %{request | material: :audio},
               context
             )

    assert {:error, :reader_not_authorized} =
             ReleasePreflight.check(
               record,
               request,
               put_in(context, [:reader, :active], false)
             )
  end

  test "no malformed map or foreign grant reaches an optimistic eligibility" do
    record = opened()
    request = request(record)
    context = observed(record)

    assert {:error, :invalid_release_request} =
             ReleasePreflight.check(record, Map.delete(request, :expected_digest), context)

    assert {:error, :invalid_release_request} =
             ReleasePreflight.check(record, Map.put(request, :access_token, "forged"), context)

    assert {:error, :invalid_record_snapshot} =
             ReleasePreflight.check(%{record | grants: nil}, request, context)

    assert {:error, :invalid_record_snapshot} =
             ReleasePreflight.check(
               %{
                 record
                 | grants: MapSet.put(record.grants, {{:sponsor, "funded"}, :audio, :public})
               },
               request,
               context
             )

    assert {:error, :invalid_release_observation} =
             ReleasePreflight.check(record, request, %{context | policy: %{}})

    assert {:error, :invalid_release_request} =
             ReleasePreflight.check(record, nil, context)

    assert {:error, :invalid_release_observation} =
             ReleasePreflight.check(record, request, nil)
  end

  test "preflight has no power to mint new publication or reverse a withdrawal" do
    record = opened()
    request = request(record)
    context = observed(record)
    assert {:ok, :preflight_eligible} = ReleasePreflight.check(record, request, context)

    {:ok, withdrawn} =
      Access.review(record, @scope, {:community, "council"}, :revoke, :transcript, :research, 3)

    assert {:error, :stale_record_revision} =
             ReleasePreflight.check(withdrawn, request, context)

    assert {:error, :consent_not_unanimous} =
             ReleasePreflight.check(
               withdrawn,
               request(withdrawn),
               observed(withdrawn)
             )
  end
end
