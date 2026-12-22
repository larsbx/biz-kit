defmodule StorefrontHost.Home do
  @moduledoc """
  One business's home: its membership, the licence keys it trusts, what it
  holds and has installed (`EntitlementCore.Owner`), and its guidance ledger
  (`GuidanceCore.Ledger`). Phase C1 of ADR 2026-12-09 (owned software,
  membership and marketplace) runs through it.

  Every command passes `MembershipCore.admit/3` first, so membership is
  decided in one place, and:

    H4 (M1) A local command does not read the membership: on any day, its
       result and the home it leaves, membership aside, are the same for a
       member, a home in grace and a lapsed home.
    H5 The relay read (an advisor reading the member's records from
       elsewhere) is the one network command: it reaches the ledger only
       while the membership is active. Refused, it never arrives, so the
       ledger records nothing and the home is unchanged.
    H6 Granting, revoking and on-site reads are local: the member controls
       an advisor's access, and the ledger records it (A1-A7), whatever the
       membership.

  Results: `:ok` or `{:ok, value}` on success, `{:error, reason}` otherwise.
  """

  alias EntitlementCore.Owner
  alias GuidanceCore.Ledger
  alias LicenceCore.Trust
  alias MembershipCore.Membership

  @enforce_keys [:id, :membership, :trust, :owner, :guidance]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          membership: Membership.t(),
          trust: Trust.t(),
          owner: Owner.t(),
          guidance: Ledger.t()
        }

  @type local ::
          {:verify_licence, term(), pos_integer()}
          | {:accept, term()}
          | {:install, Owner.ref(), String.t()}
          | {:run, Owner.ref()}
          | {:grant, String.t(), String.t(), Date.t()}
          | {:revoke, String.t()}
          | {:read, String.t(), String.t()}
          | :export
  @type network :: {:relay_read, String.t(), String.t()}
  @type result :: :ok | {:ok, term()} | {:error, atom()}

  @spec new(String.t(), Membership.t(), Trust.t(), %{String.t() => binary()}) :: t()
  def new(id, %Membership{home: id} = membership, %Trust{} = trust, keys) when is_map(keys),
    do: %__MODULE__{
      id: id,
      membership: membership,
      trust: trust,
      owner: Owner.new(id, keys),
      guidance: Ledger.new(id)
    }

  @doc """
  Takes the membership the cooperative now grants this home
  (`MembershipCore.Cooperative`, as a verified `StorefrontHost.MemberCert`
  carries it). No host renews a membership: dues are paid to the cooperative
  and recorded on its Log. Another home's membership is refused.
  """
  @spec adopt(t(), Membership.t()) :: t()
  def adopt(%__MODULE__{id: id} = home, %Membership{home: id} = membership),
    do: %{home | membership: membership}

  @doc "Runs `request` on `today`, through the membership gate."
  @spec run(t(), {:local, local()} | {:network, network()}, Date.t()) :: {result(), t()}
  def run(%__MODULE__{} = home, {_kind, command} = request, %Date{} = today) do
    if MembershipCore.admit(gate(request), home.membership, today),
      do: command(home, command, today),
      else: {{:error, :not_member}, home}
  end

  defp gate({:local, command}), do: {:local, name(command)}
  defp gate({:network, {:relay_read, _, _}}), do: {:network, :guidance}

  defp name(command) when is_atom(command), do: command
  defp name(command) when is_tuple(command), do: elem(command, 0)

  # H4: none of these reads home.membership.
  defp command(home, {:verify_licence, certificate, line}, _today),
    do: {LicenceCore.verify(certificate, home.id, line, home.trust), home}

  defp command(home, {:accept, entitlement}, _today) do
    case Owner.accept(home.owner, entitlement) do
      {:ok, again, owner} -> {{:ok, again}, %{home | owner: owner}}
      {:error, reason, _owner} -> {{:error, reason}, home}
    end
  end

  defp command(home, {:install, ref, lock}, _today) do
    case Owner.install(home.owner, ref, lock) do
      {:ok, owner} -> {:ok, %{home | owner: owner}}
      {:error, reason, _owner} -> {{:error, reason}, home}
    end
  end

  defp command(home, {:run, ref}, _today), do: {{:ok, Owner.admit?(home.owner, ref)}, home}

  defp command(home, {:grant, advisor, scope, until}, today) do
    case Ledger.grant(home.guidance, home.id, advisor, scope, today, until) do
      {:ok, ledger} -> {:ok, %{home | guidance: ledger}}
      {:error, :invalid} -> {{:error, :invalid}, home}
    end
  end

  defp command(home, {:revoke, advisor}, today),
    do: {:ok, %{home | guidance: Ledger.revoke(home.guidance, advisor, today)}}

  # H5 and H6: the same ledger read, reached on site or through the relay.
  defp command(home, {read, advisor, scope}, today) when read in [:read, :relay_read] do
    case Ledger.read(home.guidance, advisor, scope, today) do
      {:ok, ledger} -> {:ok, %{home | guidance: ledger}}
      {:error, reason, ledger} -> {{:error, reason}, %{home | guidance: ledger}}
    end
  end

  defp command(home, :export, _today),
    do:
      {{:ok, %{installed: Owner.installed(home.owner), guidance: Ledger.entries(home.guidance)}},
       home}
end
