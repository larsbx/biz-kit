defmodule StorefrontHost.VendorMembership do
  @moduledoc """
  Optional vendor-side adapter for a trusted cooperative Log projection.

  The vendor supplies the registration (actor => {chapter, entity, fingerprint}),
  the replayed projection and its own signer. Never take these from a seller's
  request. Only the actor is selected by the caller. A chapter, entity or key
  cannot be substituted by a field in the record. Buyers still verify the
  existing vendor v1 payload, which makes no claim about Log provenance.
  """

  alias MembershipCore.{Cooperative, Membership}
  alias StorefrontHost.MemberCert

  def issue(actor, registrations, %{memberships: rows}, %Date{} = day, vendor)
      when is_map(rows) and is_map(registrations) do
    with {chapter, entity, fp}
         when is_binary(chapter) and chapter != "" and is_binary(entity) and entity != "" and
                is_binary(fp) and byte_size(fp) == 64 <-
           Map.get(registrations, actor),
         {:ok, <<_::256>>} <- Base.decode16(fp, case: :lower),
         records = for({{^chapter, _, ^entity}, row} <- rows, do: row),
         m = Cooperative.membership(entity, records),
         true <- Membership.status(m, day) in [:active, :grace] do
      %{key_id: id, sign: sign, trust: keys} = vendor
      cert = MemberCert.issue(actor, fp, m.paid_through, m.grace_days, day, id, sign)
      with {:ok, _} <- MemberCert.verify(cert, keys), do: {:ok, cert}
    else
      false -> {:error, :not_member}
      _ -> {:error, :unregistered}
    end
  end
end
