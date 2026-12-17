defmodule StorefrontHost do
  @moduledoc """
  A local, in-memory host for the public storefront (ADR 2026-12-09 owned
  software, B1, S1, S3): `StorefrontHost.Demo` seeds one seller's shop with
  a truthful listing, `StorefrontHost.Server` serves `StorefrontCore.Web`
  over HTTP, and `StorefrontHost.Verify` checks a bought entitlement offline.

      cd apps/storefront_host
      mix storefront.demo                       # http://localhost:4000
      mix storefront.verify entitlement.json keys.json --holder NAME --lock LOCK

  Payments go through `PaymentPort.TestAdapter` only; nothing is charged.
  The store lives in memory and the signing key is fresh on every start.
  """
end
