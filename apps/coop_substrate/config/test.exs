import Config

config :coop_substrate, CoopSubstrate.EventStore, database: "coop_substrate_eventstore_test"

config :coop_substrate, CoopSubstrate.Records, database: "coop_substrate_eventstore_test"

config :coop_substrate, artifact_dir: "tmp/test_artifacts"
config :coop_substrate, harness_keys_dir: "tmp/test_keys"

# Multiple tests deliberately kill or move the appender in the same five-second window.
config :coop_substrate, supervisor_max_restarts: 20

config :coop_substrate, :group_buy_clock, CoopSubstrate.GroupBuyClock
config :coop_substrate, :procurement_clock, CoopSubstrate.ProcurementTestClock
config :coop_substrate, :scf_clock, CoopSubstrate.ProcurementTestClock
