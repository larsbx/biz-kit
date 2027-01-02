defmodule BizKit.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      start_permanent: Mix.env() == :prod,
      deps: [],
      releases: [
        biz_kit: [
          applications: [
            keel: :permanent,
            biz_kit_cluster: :permanent,
            coop_substrate: :permanent,
            biz_kit_identity: :permanent,
            dispatch: :permanent,
            spruce_goose: :permanent,
            task_host: :permanent,
            school_ops: :permanent,
            bizops_kb: :permanent
          ],
          # Inherited from spruce_goose's release: self-contained runtime and
          # unstripped beams (its provenance chunks must survive the build).
          include_erts: true,
          strip_beams: false
        ],
        # The ledger, the task host (sign-in, the task view, its API and the
        # change feed) and SpruceGoose (the CLI service, until it retires),
        # without dispatch, which cannot boot in production until its
        # integrations are configured (docs/deploy.md). Nothing here depends
        # on dispatch.
        orchestration: [
          applications: [
            biz_kit_cluster: :permanent,
            coop_substrate: :permanent,
            biz_kit_identity: :permanent,
            spruce_goose: :permanent,
            task_host: :permanent,
            school_ops: :permanent,
            bizops_kb: :permanent
          ],
          include_erts: true,
          strip_beams: false
        ],
        # The rebuilt eatsbot: the ledger that admits every order step and the
        # cash-only storefront and kitchen board (apps/restaurant_host).
        restaurant: [
          applications: [
            biz_kit_cluster: :permanent,
            # Replaying catalog events uses Money/Localize. Start that runtime
            # before the ledger, including when recovering a populated store.
            commerce_core: :permanent,
            coop_substrate: :permanent,
            restaurant_host: :permanent
          ],
          include_erts: true,
          strip_beams: false
        ],
        procurement: [
          applications: [
            biz_kit_cluster: :permanent,
            coop_substrate: :permanent,
            procurement_host: :permanent
          ],
          runtime_config_path: "config/procurement_runtime.exs",
          include_erts: true,
          strip_beams: false
        ],
        # Algerian (SCF) accounting: the ledger that admits every écriture and
        # the accountant's console and API (apps/scf_host).
        scf: [
          applications: [
            biz_kit_cluster: :permanent,
            coop_substrate: :permanent,
            scf_host: :permanent
          ],
          runtime_config_path: "config/scf_runtime.exs",
          include_erts: true,
          strip_beams: false
        ],
        # The owned-software home (ADR 2026-12-09, phase C0): the licence,
        # entitlement, membership and guidance components behind
        # StorefrontHost.Home and its installer, with no database and no
        # network service unless asked, so it installs and runs with
        # networking off (scripts/home-release-offline.sh). Asked with
        # StorefrontHost.CLI, it serves a durable networked home (roadmap
        # gate N1, scripts/network-home-release.sh).
        home: [
          applications: [storefront_host: :permanent],
          runtime_config_path: "config/home_runtime.exs",
          include_erts: true,
          steps: [:assemble, :tar]
        ]
      ] ++ acceptance_releases(Mix.env())
    ]
  end

  # The isolated runner embeds synthetic test helpers and its own runtime guard.
  defp acceptance_releases(:test) do
    [
      dispatch_acceptance: [
        applications: [dispatch: :permanent, coop_substrate: :load],
        runtime_config_path: "config/dispatch_acceptance_runtime.exs",
        include_erts: true,
        strip_beams: false
      ]
    ]
  end

  defp acceptance_releases(_), do: []
end
