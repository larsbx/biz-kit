# Runtime configuration of the home release (mix.exs, phase C0 of ADR
# 2026-12-09): deliberately empty. The home reads its install directory and
# nothing else: no secrets, no database, no network endpoint.
import Config
