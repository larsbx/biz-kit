defmodule MembershipCore do
  @moduledoc """
  Platform membership (docs/architecture/2026-12-09-membership-core-gate.md):
  the gate for network services, and a seller's listings through lapse and
  grace (`MembershipCore.Seller`).

  `admit/3` is the only place membership decides anything, and it decides
  network services only (M1): a local command is admitted whatever the
  membership, on any day. A request it does not know is refused by a
  `FunctionClauseError`, never admitted by default.
  """

  alias MembershipCore.Membership

  @network [:directory, :relay, :guidance, :publish]

  @type request :: {:local, atom()} | {:network, :directory | :relay | :guidance | :publish}

  @doc "Whether `request` is admitted for `membership` on `today`."
  @spec admit(request(), Membership.t(), Date.t()) :: boolean()
  def admit({:local, command}, %Membership{}, %Date{}) when is_atom(command), do: true

  def admit({:network, service}, %Membership{} = m, %Date{} = today) when service in @network,
    do: Membership.status(m, today) == :active
end
