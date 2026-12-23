defmodule BizKit.Console do
  @moduledoc """
  The parts every single-credential, server-signing console shares: the SCF
  accountant's console (`ScfHost`) and the procurement coordinator's
  (`ProcurementHost`).

  Such a console has one person behind one high-entropy token, configured
  only as its SHA-256 digest, and a server-held signing key granted to it in
  the ledger. Sign-in opens a cookie session bound to that grant version and
  that credential, so a new grant or a rotated token ends every session. The
  ledger grant stays authoritative: each host re-checks it on every read and
  write; nothing here authorizes anything by itself.

    * `BizKit.Console.Credential`: token check and secret lengths.
    * `BizKit.Console.Session`: open, check and close the bound session.
    * `BizKit.Console.Response`: strict headers, 303 redirects, HTML pages.

  What differs per console (its plug stack, its pages, how it builds a
  signing context) stays in the host.
  """
end
