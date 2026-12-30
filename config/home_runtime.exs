# Runtime configuration of the home release (mix.exs, phase C0 of ADR
# 2026-12-09): deliberately empty. The home reads its install directory and
# nothing else: no secrets and no database. A networked home
# (StorefrontHost.CLI, roadmap gate N1) takes its directory, address and
# port on its command line, not from here.
import Config
