defmodule CoopSubstrate.MembershipDuesRuleTest do
  @moduledoc """
  The core names no domain (P10, docs/architecture/2026-12-22-domain-port.md),
  so `Projections.Membership.extend/2` states the dues rule itself rather than
  calling `MembershipCore.Membership`. This holds the two to one meaning: on
  every input, the core's extension is G7 (`Membership.renew/3`) under the
  9999-12-31 bound (`Membership.fits?/2`), and refuses exactly what they
  refuse. membership_core is a test-only dependency of the core.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias CoopSubstrate.Projections.Membership, as: Core
  alias MembershipCore.Membership

  @first Date.to_gregorian_days(~D[2000-01-01])
  @last Date.to_gregorian_days(~D[9999-12-31])

  defp day, do: map(integer(@first..@last), &Date.from_gregorian_days/1)

  # Mostly small, sometimes near the bound, sometimes far past it.
  defp span(min),
    do: one_of([integer(min..400), integer(min..3_000_000), integer(min..(2 ** 63 - 1))])

  # What membership_core says the record becomes.
  defp domain(record, paid_on, days, grace) do
    from = Enum.max([paid_on | List.wrap(record.paid_through)], Date)

    if Membership.fits?(from, days + grace) do
      paid =
        "home"
        |> Membership.new(record.paid_through || paid_on, grace)
        |> Membership.renew(paid_on, days)

      {:ok, %{record | paid_through: paid.paid_through, grace_days: grace}}
    else
      :error
    end
  end

  property "the core's extension is membership_core's, refusals included" do
    check all(
            held <- one_of([constant(nil), day()]),
            held_grace <- integer(0..30),
            paid_on <- day(),
            days <- span(1),
            grace <- span(0),
            max_runs: 2_000
          ) do
      record = %{state: :member, paid_through: held, grace_days: held && held_grace}

      # A held day may itself overrun once its grace is added; the domain then
      # refuses to build it, and the core only ever holds what it admitted.
      if held == nil or Membership.fits?(held, held_grace) do
        payload = %{
          "paid_on" => Date.to_iso8601(paid_on),
          "days" => days,
          "grace_days" => grace
        }

        assert Core.extend(record, payload) == domain(record, paid_on, days, grace)
      end
    end
  end

  test "a record exactly at the bound, and one day past it" do
    record = %{state: :member, paid_through: nil, grace_days: nil}
    last = Date.diff(~D[9999-12-31], ~D[2026-01-10])
    at = %{"paid_on" => "2026-01-10", "days" => last - 7, "grace_days" => 7}

    assert {:ok, %{paid_through: ~D[9999-12-24]}} = Core.extend(record, at)
    assert Core.extend(record, %{at | "days" => last - 6}) == :error
  end
end
