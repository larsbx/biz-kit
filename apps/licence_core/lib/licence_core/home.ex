defmodule LicenceCore.Home do
  @moduledoc """
  A home's licence state, as pure transitions: what it trusts, what it has
  installed, and its membership and network as the host reports them.

  Membership and the network are recorded and never read by `install/3` or
  `admit?/1` (R7, R9); no transition but `install/3` changes what is
  installed, and none removes it (R8).
  """

  alias LicenceCore.{RevocationList, Trust}

  @enforce_keys [:id, :trust]
  defstruct id: nil, trust: nil, installed: nil, member: true, online: true

  @type installed :: %{licence: String.t(), line: pos_integer()}
  @type t :: %__MODULE__{
          id: String.t(),
          trust: Trust.t(),
          installed: installed() | nil,
          member: boolean(),
          online: boolean()
        }

  @spec new(String.t(), Trust.t()) :: t()
  def new(id, %Trust{} = trust) when is_binary(id), do: %__MODULE__{id: id, trust: trust}

  @doc "Installs `line` on `certificate` if `LicenceCore.verify/4` accepts it; a refusal changes nothing."
  @spec install(t(), term(), pos_integer()) :: {:ok, t()} | {:error, LicenceCore.reason(), t()}
  def install(%__MODULE__{} = home, certificate, line) do
    case LicenceCore.verify(certificate, home.id, line, home.trust) do
      :ok -> {:ok, %{home | installed: %{licence: certificate.id, line: line}}}
      {:error, reason} -> {:error, reason, home}
    end
  end

  @doc "Accepts a revocation list into the home's trust (R6). It never touches what is installed (R8)."
  @spec receive_list(t(), RevocationList.t()) :: {:ok, t()} | {:error, atom(), t()}
  def receive_list(%__MODULE__{} = home, list) do
    case Trust.accept(home.trust, list) do
      {:ok, trust} -> {:ok, %{home | trust: trust}}
      {:error, reason} -> {:error, reason, home}
    end
  end

  @spec set_member(t(), boolean()) :: t()
  def set_member(%__MODULE__{} = home, member) when is_boolean(member),
    do: %{home | member: member}

  @spec set_online(t(), boolean()) :: t()
  def set_online(%__MODULE__{} = home, online) when is_boolean(online),
    do: %{home | online: online}

  @spec installed(t()) :: installed() | nil
  def installed(%__MODULE__{installed: installed}), do: installed

  @doc "Whether a local command is admitted: exactly when a release is installed (R9)."
  @spec admit?(t()) :: boolean()
  def admit?(%__MODULE__{installed: installed}), do: installed != nil
end
