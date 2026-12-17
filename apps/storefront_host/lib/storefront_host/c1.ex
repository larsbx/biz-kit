defmodule StorefrontHost.C1 do
  @moduledoc """
  The local suite of phase C1 (ADR 2026-12-09: "a lapsed home passes the
  same local test suite as a member home"): one script of local commands
  run through `StorefrontHost.Home`, shared by the in-process gate
  (test/phases/c1_test.exs) and by `StorefrontHost.Install.suite/1`, which
  runs it in a separately started process on an installed home.

  `digest/2` fingerprints a run: its results and the home it leaves,
  membership aside. Two homes pass "the same suite" when their digests are
  equal.
  """

  alias StorefrontHost.Home

  @advisor "Bea Books"

  @doc """
  The suite for a home holding `certificate` (licence line 1) and the
  bought `entitlement` of `lock`, starting on `today`.
  """
  def steps(certificate, entitlement, lock, today) do
    ref = {entitlement.seller, entitlement.id}
    later = Date.add(today, 4)

    [
      {today, {:verify_licence, certificate, 1}},
      {today, {:verify_licence, certificate, 2}},
      {today, {:verify_licence, %{certificate | licensee: "Mallory"}, 1}},
      {today, {:accept, entitlement}},
      {today, {:accept, entitlement}},
      {today, {:install, ref, "sha256:wrong"}},
      {today, {:install, ref, lock}},
      {today, {:run, {entitlement.seller, entitlement.release}}},
      {today, {:run, {entitlement.seller, "clinic"}}},
      {today, {:grant, @advisor, "ledger", Date.add(today, 15)}},
      {today, {:read, @advisor, "ledger"}},
      {today, {:read, @advisor, "payroll"}},
      {later, {:revoke, @advisor}},
      {later, {:read, @advisor, "ledger"}},
      {Date.add(later, 1), :export}
    ]
  end

  @doc "Runs `steps` as local commands on `home`: the results and the home left."
  def run(home, steps),
    do:
      Enum.map_reduce(steps, home, fn {day, command}, home ->
        Home.run(home, {:local, command}, day)
      end)

  @doc "`home` with its membership taken out, for comparing homes (H4)."
  def without_membership(%Home{} = home), do: %{home | membership: nil}

  @doc "SHA-256 (lower-case hex) of `results` and `home`, membership aside."
  def digest(results, %Home{} = home),
    do:
      :sha256
      |> :crypto.hash(
        :erlang.term_to_binary({results, without_membership(home)}, [:deterministic])
      )
      |> Base.encode16(case: :lower)
end
