defmodule ProofBankCore.ActivationsTest do
  @moduledoc "Rules X1-X6 of docs/architecture/2026-12-23-extension-activation.md."
  use ExUnit.Case, async: true

  alias ProofBankCore.{Activations, Approvals, DomainSpec}

  @chapter "ch"
  @owner %{role: "governance", key_id: "owner", pubkey: "owner-pub"}

  setup_all do
    {:ok, spec} =
      "fixtures/bakery.json" |> Path.expand(__DIR__) |> File.read!() |> DomainSpec.parse()

    digest = DomainSpec.digest(spec)

    [propose, approve] = [
      Approvals.propose("t", spec),
      Approvals.decide("t", digest, "approve", 0)
    ]

    %{
      proposed: specifications([propose]),
      approved: specifications([propose, approve]),
      revoked: specifications([propose, approve, Approvals.decide("t", digest, "revoke", 1)]),
      ovens: %{id: "ovens", version: "1.0.0", specification: digest, requires: []}
    }
  end

  defp specifications(commands) do
    Enum.reduce(commands, Approvals.init(), fn command, state ->
      env = envelope(@owner, command)
      view = %{role_keys: keys(), specifications: state}
      :ok = Approvals.check(env, view)
      Approvals.fold(env, view)
    end)
  end

  defp keys, do: %{{@chapter, "governance"} => %{@owner.key_id => @owner.pubkey}}

  defp envelope(signer, {type, payload}),
    do: %{type: type, chapter_id: @chapter, signers: [signer], payload: payload}

  defp append(state, commands, specifications, signer \\ @owner) do
    Enum.reduce_while(List.wrap(commands), {:ok, state}, fn command, {:ok, state} ->
      env = envelope(signer, command)
      view = %{role_keys: keys(), specifications: specifications, extensions: state}

      case Activations.check(env, view) do
        :ok -> {:cont, {:ok, Activations.fold(env, view)}}
        refusal -> {:halt, refusal}
      end
    end)
  end

  defp enable(release, version, tenant \\ "t"), do: Activations.enable(tenant, release, version)
  defp disable(id, version), do: Activations.disable("t", id, version)

  # As the append gate asks it, of an event of the tenant's.
  defp on?(state, release, tenant \\ "t", chapter \\ @chapter) do
    env = %{chapter_id: chapter, payload: %{"tenant_id" => tenant}}
    Activations.enabled?(state, env, release)
  end

  test "X1 only a declared governance key, by name and by key, decides", ctx do
    for signer <- [%{@owner | pubkey: "other-pub"}, %{@owner | key_id: "other"}],
        do:
          assert(
            {:error, :extension_governance_not_declared} =
              append(%{}, enable(ctx.ovens, 0), ctx.approved, signer)
          )
  end

  test "X2 a release is enabled only while the text it implements is approved", ctx do
    enable = enable(ctx.ovens, 0)
    assert {:error, :unknown_specification} = append(%{}, enable, %{})
    assert {:error, {:specification_is, :PROPOSED}} = append(%{}, enable, ctx.proposed)
    assert {:error, {:specification_is, :REVOKED}} = append(%{}, enable, ctx.revoked)

    # Another tenant's approval is not this one's.
    assert {:error, :unknown_specification} =
             append(%{}, enable(ctx.ovens, 0, "other"), ctx.approved)

    assert {:ok, state} = append(%{}, enable, ctx.approved)
    assert on?(state, ctx.ovens)
  end

  test "X3 what is on is that exact release, for that tenant and chapter",
       %{ovens: ovens} = ctx do
    refute on?(%{}, ovens)
    {:ok, state} = append(%{}, enable(ovens, 0), ctx.approved)
    refute on?(state, ovens, "other")
    refute on?(state, ovens, "t", "elsewhere")
    refute on?(state, %{ovens | id: "other"})
    refute on?(state, %{ovens | version: "1.0.1"})
    refute on?(state, %{ovens | specification: "other"})
    refute on?(state, %{ovens | requires: ["other"]})
    refute Activations.enabled?(state, %{chapter_id: @chapter, payload: %{}}, ovens)
  end

  test "X4 a decision names the state its signer saw", %{ovens: ovens} = ctx do
    assert {:error, :stale_version} = append(%{}, enable(ovens, 1), ctx.approved)
    {:ok, state} = append(%{}, enable(ovens, 0), ctx.approved)
    assert {:error, :stale_version} = append(state, disable("ovens", 0), ctx.approved)

    assert {:error, :stale_version} =
             append(state, enable(%{ovens | version: "2.0.0"}, 0), ctx.approved)

    assert {:error, :extension_already_enabled} = append(state, enable(ovens, 1), ctx.approved)

    {:ok, state} = append(state, disable("ovens", 1), ctx.approved)
    refute on?(state, ovens)
    assert {:error, :extension_not_enabled} = append(state, disable("ovens", 2), ctx.approved)
    assert {:error, :extension_not_enabled} = append(state, disable("other", 0), ctx.approved)
    {:ok, state} = append(state, enable(ovens, 2), ctx.approved)
    assert on?(state, ovens)
  end

  test "X4 an upgrade and a rollback are one decision each", %{ovens: ovens} = ctx do
    next = %{ovens | version: "1.1.0"}
    {:ok, state} = append(%{}, [enable(ovens, 0), enable(next, 1)], ctx.approved)
    assert {on?(state, ovens), on?(state, next)} == {false, true}
    {:ok, state} = append(state, enable(ovens, 2), ctx.approved)
    assert {on?(state, ovens), on?(state, next)} == {true, false}
  end

  test "X5 nothing is on without what it requires", %{ovens: ovens} = ctx do
    shop = %{ovens | id: "shop", requires: ["ovens"]}

    assert {:error, {:requires_extension, "ovens"}} = append(%{}, enable(shop, 0), ctx.approved)
    {:ok, state} = append(%{}, [enable(ovens, 0), enable(shop, 0)], ctx.approved)
    assert {:error, {:required_by, "shop"}} = append(state, disable("ovens", 1), ctx.approved)

    # Replacing what is required leaves it on throughout.
    assert {:ok, _} = append(state, enable(%{ovens | version: "1.1.0"}, 1), ctx.approved)

    {:ok, state} = append(state, [disable("shop", 1), disable("ovens", 1)], ctx.approved)
    assert {:error, {:requires_extension, "ovens"}} = append(state, enable(shop, 2), ctx.approved)
    # What is off requires nothing.
    assert {:ok, _} = append(state, enable(ovens, 2), ctx.approved)

    ring = %{ovens | requires: ["shop"]}
    {:ok, state} = append(%{}, [enable(ovens, 0), enable(shop, 0)], ctx.approved)
    assert {:error, {:requires_extension, "shop"}} = append(%{}, enable(ring, 0), ctx.approved)
    assert {:error, :extension_requires_itself} = append(state, enable(ring, 1), ctx.approved)
  end

  test "X6 a malformed release is refused", %{ovens: ovens} = ctx do
    for change <- [
          %{id: ""},
          %{id: "Ovens"},
          %{id: String.duplicate("a", 65)},
          %{version: "1.0"},
          %{version: "1.0.0\n"},
          %{requires: "ovens"},
          %{requires: ["b", "a"]},
          %{requires: ["a", "a"]},
          %{requires: [1]},
          %{requires: ["A"]}
        ],
        do:
          assert(
            {:error, :malformed_release} =
              append(%{}, enable(Map.merge(ovens, change), 0), ctx.approved)
          )
  end

  test "command/5 is what a person signs for a running release", %{ovens: ovens} = ctx do
    commands = &Activations.command(&1, @chapter, "t", ovens, &2)
    assert {:error, :extension_not_enabled} = commands.(%{}, "disable")
    assert {:error, :unknown_extension_action} = commands.(%{}, "explode")
    assert {:ok, enable} = commands.(%{}, "enable")
    {:ok, state} = append(%{}, enable, ctx.approved)
    assert {:error, :extension_already_enabled} = commands.(state, "enable")
    assert {:ok, disable} = commands.(state, "disable")
    {:ok, state} = append(state, disable, ctx.approved)
    assert %{"ovens" => %{status: :DISABLED, version: 2}} = Activations.all(state, @chapter, "t")
  end
end
