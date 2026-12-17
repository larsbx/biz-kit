defmodule GuidanceCore do
  @moduledoc """
  Professional guidance as a scoped grant (ADR 2026-12-09 owned software, G1;
  docs/architecture/2026-12-14-guidance-core-grant.md).

  An advisor sees a member's records only through a grant the member gave:
  explicit, scoped, time-bounded and revocable, and recorded with every read
  attempt in the member's own ledger (`GuidanceCore.Ledger`). Nothing here
  takes a membership: an advisor's own Biz-kit membership admits nothing.
  """
end
