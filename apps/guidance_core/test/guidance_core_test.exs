defmodule GuidanceCoreTest do
  @moduledoc """
  Contract tests for guidance_core (docs/architecture/2026-12-14-guidance-core-grant.md;
  ADR 2026-12-09 owned software, G1). Rules A1-A7.
  """
  use ExUnit.Case, async: true

  alias GuidanceCore.Ledger

  @day ~D[2026-01-01]
  defp d(n), do: Date.add(@day, n)
  defp ledger, do: Ledger.new("acme")

  defp granted(advisor \\ "ada", scope \\ "books", until \\ d(2)) do
    {:ok, l} = Ledger.grant(ledger(), "acme", advisor, scope, @day, until)
    l
  end

  describe "A1 no grant, no access" do
    test "an advisor without a grant is refused" do
      assert {:error, :no_grant, _} = Ledger.read(ledger(), "ada", "books", @day)
    end

    test "an advisor with a live grant reads its scope" do
      assert {:ok, _} = Ledger.read(granted(), "ada", "books", @day)
    end

    test "a grant to one advisor admits no other" do
      assert {:error, :no_grant, _} = Ledger.read(granted("ada"), "bob", "books", @day)
    end
  end

  describe "A2 scope" do
    test "a grant covers only the scope it names" do
      assert {:error, :scope, _} = Ledger.read(granted(), "ada", "payroll", @day)
    end

    test "a new grant replaces the advisor's previous one, scope included" do
      {:ok, l} = Ledger.grant(granted("ada", "books"), "acme", "ada", "payroll", @day, d(2))
      assert {:ok, _} = Ledger.read(l, "ada", "payroll", @day)
      assert {:error, :scope, _} = Ledger.read(l, "ada", "books", @day)
    end
  end

  describe "A3 term" do
    test "a grant admits up to the day before `until` and not from it" do
      l = granted("ada", "books", d(2))
      assert {:ok, _} = Ledger.read(l, "ada", "books", d(1))
      assert {:error, :expired, _} = Ledger.read(l, "ada", "books", d(2))
      assert {:error, :expired, _} = Ledger.read(l, "ada", "books", d(9))
    end

    test "a grant admits nothing before the day it is given" do
      {:ok, l} = Ledger.grant(ledger(), "acme", "ada", "books", d(3), d(5))
      refute Ledger.admits?(l, "ada", "books", d(2))
      assert {:error, :not_started, _} = Ledger.read(l, "ada", "books", d(2))
      assert {:ok, _} = Ledger.read(l, "ada", "books", d(3))
    end

    test "a grant whose term does not end after today is invalid and not recorded" do
      assert {:error, :invalid} = Ledger.grant(ledger(), "acme", "ada", "books", @day, @day)
      assert {:error, :invalid} = Ledger.grant(ledger(), "acme", "ada", "", @day, d(1))
    end
  end

  describe "A4 revoke" do
    test "a revoked grant admits nothing from that moment" do
      l = granted()
      assert {:ok, l} = Ledger.read(l, "ada", "books", @day)
      l = Ledger.revoke(l, "ada", @day)
      assert {:error, :no_grant, _} = Ledger.read(l, "ada", "books", @day)
    end

    test "revoking without a grant changes no grant" do
      l = Ledger.revoke(ledger(), "ada", @day)
      assert Ledger.grants(l) == %{}
    end
  end

  describe "A5 ledger" do
    test "every grant, refusal, revocation and read attempt appends one entry, in order" do
      l = ledger()
      {:error, :not_grantor, l} = Ledger.grant(l, "ada", "ada", "books", @day, d(2))
      {:ok, l} = Ledger.grant(l, "acme", "ada", "books", @day, d(2))
      {:ok, l} = Ledger.read(l, "ada", "books", d(1))
      {:error, :scope, l} = Ledger.read(l, "ada", "payroll", d(1))
      l = Ledger.revoke(l, "ada", d(1))
      l = Ledger.revoke(l, "bob", d(1))
      {:error, :no_grant, l} = Ledger.read(l, "ada", "books", d(1))

      assert Ledger.entries(l) == [
               %{kind: :grant, by: "ada", advisor: "ada", scope: "books", ok: false, on: @day},
               %{kind: :grant, by: "acme", advisor: "ada", scope: "books", ok: true, on: @day},
               %{kind: :read, by: "ada", advisor: "ada", scope: "books", ok: true, on: d(1)},
               %{kind: :read, by: "ada", advisor: "ada", scope: "payroll", ok: false, on: d(1)},
               %{kind: :revoke, by: "acme", advisor: "ada", scope: "books", ok: true, on: d(1)},
               %{kind: :revoke, by: "acme", advisor: "bob", scope: nil, ok: false, on: d(1)},
               %{kind: :read, by: "ada", advisor: "ada", scope: "books", ok: false, on: d(1)}
             ]
    end

    test "the predicate records nothing; only read/4 does" do
      l = granted()
      assert Ledger.admits?(l, "ada", "books", @day)
      assert length(Ledger.entries(l)) == 1
    end
  end

  describe "A6 grantor" do
    test "an advisor cannot grant itself access" do
      assert {:error, :not_grantor, l} = Ledger.grant(ledger(), "ada", "ada", "books", @day, d(2))
      assert {:error, :no_grant, _} = Ledger.read(l, "ada", "books", @day)
    end

    test "an advisor cannot grant another advisor access" do
      assert {:error, :not_grantor, l} = Ledger.grant(ledger(), "ada", "bob", "books", @day, d(2))
      assert Ledger.grants(l) == %{}
    end
  end

  describe "A7 membership grants nothing" do
    test "the read decision depends only on the member's own grants" do
      # The API has no membership input: whatever bob's Biz-kit membership,
      # without the member's grant he is refused.
      assert {:error, :no_grant, _} = Ledger.read(ledger(), "bob", "books", @day)
      refute Ledger.admits?(ledger(), "bob", "books", @day)
    end
  end
end
