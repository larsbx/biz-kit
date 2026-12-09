defmodule LicenceCore do
  @moduledoc """
  Offline licence verification (docs/architecture/2026-12-09-licence-core-verification.md).

  `verify/4` is a pure function of the certificate, the installing home, the
  release line and what the home trusts. It reads no network, clock, vendor
  service or membership, so a licence verifies on a machine that never
  connects (R7), and nothing here can stop an installed home (R8).
  """

  alias LicenceCore.{Canonical, Certificate, Trust}

  @type reason :: :malformed | :forged | :tampered | :wrong_holder | :wrong_line | :revoked

  @doc """
  `:ok` when `certificate` was signed by a key `trust` pins (R1), is unaltered
  (R2), names `home` (R3) and `line` (R4), and is not on a list `trust`
  accepted (R5). Otherwise the first failing reason, in that order.
  """
  @spec verify(term(), String.t(), pos_integer(), Trust.t()) :: :ok | {:error, reason()}
  def verify(certificate, home, line, %Trust{} = trust) do
    cond do
      not Certificate.well_formed?(certificate) -> {:error, :malformed}
      Trust.key(trust, certificate.key_id) == :error -> {:error, :forged}
      not signed?(certificate, trust) -> {:error, :tampered}
      certificate.licensee != home -> {:error, :wrong_holder}
      certificate.line != line -> {:error, :wrong_line}
      Trust.revoked?(trust, certificate.id) -> {:error, :revoked}
      true -> :ok
    end
  end

  defp signed?(certificate, trust) do
    {:ok, public} = Trust.key(trust, certificate.key_id)
    Canonical.signed_by?(Certificate.payload(certificate), certificate.signature, public)
  end
end
