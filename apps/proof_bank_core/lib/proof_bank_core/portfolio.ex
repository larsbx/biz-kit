defmodule ProofBankCore.Portfolio do
  @moduledoc """
  Repository-derived **draft** Proof Bank intake for Biz-kit and all its
  in-umbrella applications. This is an owner-review backlog, not an
  approved specification, a proof of an implementation, or a grant.

  Source files establish package identity; proposed requirements need
  domain owner review. Referenced formal files are leads for *investigation*,
  not evidence that the property has been proven. This module performs no
  I/O except an explicitly requested directory inventory check.
  """

  @catalog_version "proof-bank.biz-kit-portfolio.v1"

  # Source inventory: apps/*/mix.exs at repository main commit
  # 8465e31244f4c075ad5e6e562a133181e9fe5117.
  # Do not represent these draft statements as current verified guarantees.
  @applications [
    {"agent_core", :foundation, :conformance,
     "Execution profiles and agent output must not independently authorize business commands."},
    {"agent_ops_store", :foundation, :conformance,
     "Stale attempt leases and duplicate run effects must not become accepted outcomes."},
    {"barter_core", :capability, :conformance,
     "Barter proposals must not create settled or binding obligations without the specified bilateral admission."},
    {"biz_kit_cluster", :foundation, :conformance,
     "Cluster coordination must not permit a stale instance to act with revoked command authority."},
    # Added without review (PR #565); pending owner review.
    {"biz_kit_console", :foundation, :conformance,
     "A console session must be honoured only for the grant and credential it was opened under, and a credential must match only its stored digest."},
    {"biz_kit_composition", :capability, :conformance,
     "Cross-domain previews must never be mistaken for inventory reservations, orders, or fulfillment acceptance."},
    {"biz_kit_extension", :foundation, :conformance,
     "A strictly validated extension manifest and inert activation plan may not grant permissions or execute commands."},
    {"biz_kit_identity", :foundation, :conformance,
     "Revoked or expired authentication sessions and grants must not regain protected access."},
    {"bizops_kb", :capability, :conformance,
     "Packaged reads must serve the pinned reference bytes. Workflow adoption and run creation must pass their separate authorization checks."},
    {"commerce_core", :capability, :conformance,
     "Pricing must preserve currency consistency and agreed arithmetic under supported input shapes."},
    {"coop_substrate", :foundation, :lean,
     "Accepted signed business events must preserve canonical bytes, scope, idempotency and ordered replay."},
    {"dispatch", :hosted, :lean,
     "Dispatch assignments must remain organization-scoped and must not violate configured active-operator exclusivity."},
    {"dispatch_core", :capability, :conformance,
     "Transport handoff and status rules must not claim a delivery completed without required evidence."},
    {"federation_core", :capability, :conformance,
     "Remote advertisements and projections must not be interpreted as local authoritative business facts."},
    {"federation_service", :hosted, :conformance,
     "Untrusted federation messages must not bypass local signatures, scoped grants or admission."},
    {"fulfillment_core", :capability, :conformance,
     "A fulfillment request must remain distinct from an authenticated transport acceptance and final delivery."},
    {"group_buy_core", :capability, :conformance,
     "Pledges and pooled orders must not become funded or released without authoritative escrow evidence."},
    {"hawala_capability", :capability, :conformance,
     "A Biz-kit host must not sign participant financial consent or infer settlement from operational intent."},
    {"inventory_core", :capability, :conformance,
     "Concurrent reservations must preserve stock availability and versioned reservation invariants."},
    {"keel", :foundation, :conformance,
     "Ownership and operator relationships must not grant access beyond current authorized scope."},
    {"licence_core", :foundation, :lean,
     "A home installs only on a certificate a pinned key signed for it and its line, and nothing remote stops an installed home."},
    {"listing_core", :foundation, :lean,
     "A software listing is admitted exactly when truthful: its lock names the manifest it ships, and it claims no more evidence than the host verified."},
    {"guidance_core", :foundation, :lean,
     "An advisor reads a member's records only under the member's live, scoped, revocable grant, every attempt is recorded, and membership admits nothing."},
    {"marketing_core", :capability, :conformance,
     "Marketing attribution and promotions must not circumvent current consent or independently commit money."},
    {"entitlement_core", :foundation, :lean,
     "A sale's entitlement verifies offline for its holder and release lock, is recorded once, and nothing the seller does removes an install."},
    {"membership_core", :foundation, :lean,
     "Membership gates network services only, never a local command, and its lapse withdraws listings without undoing a sale."},
    # Registered without review by owner decision (2026-11-03); characterize
    # order_core, restaurant_core and restaurant_host at the next milestone.
    {"order_core", :capability, :conformance,
     "Order authorization must precede state inspection, and no lifecycle state may assert payment or settlement."},
    {"package_core", :foundation, :lean,
     "A standalone product installs offline only from its lock, pinned component digests, the buyer's entitlement and runtime licence, and may only be run."},
    {"payment_port", :foundation, :lean,
     "A sale is paid only on the seller's own provider's exact capture of the quoted total under the order's key, and entitled once, only when paid."},
    # Registered without review by owner decision (2026-11-08).
    {"procurement_host", :hosted, :conformance,
     "A command must be re-signed only after an explicit pre-append clock refusal, and never after an outcome that may have committed."},
    {"research_core", :capability, :conformance,
     "A signed sponsor or operator intent must not substitute for exact narrator and community authorization to release testimony."},
    {"restaurant_core", :capability, :conformance,
     "A restaurant event must be admitted only when signed by a device a governance grant authorized for that action."},
    {"restaurant_host", :hosted, :conformance,
     "The host must obtain a governance signature only on the device grant it showed."},
    {"sales_core", :capability, :conformance,
     "Withdrawal of marketing consent must prevent future actions under superseded consent."},
    {"school_ops", :hosted, :conformance,
     "Curriculum source revisions must be pinned and staff task completion must not imply learner attainment."},
    {"scf_core", :capability, :conformance,
     "Accepted SCF postings must preserve debit-credit equality and closed-period entries, including during retries and reversals."},
    # Registered without review by owner decision (2026-12-04).
    {"scf_host", :hosted, :conformance,
     "Every write must be a command signed under the accountant's grant, and a retry with the same command_id must return the original receipt without a second append."},
    {"spruce_goose", :hosted, :manual,
     "Existing orchestration commands must not create a second writer during signed-ledger migration."},
    {"storefront_core", :foundation, :lean,
     "A public storefront shows only an admitted listing of the shop's lock, entitles a capture at once and once, delivers only for the order's token, and never strands a pending charge."},
    {"storefront_host", :hosted, :conformance,
     "A purchase served over HTTP must yield an entitlement that verifies offline from it and the published keys alone."},
    # Registered without review by owner decision (2026-11-09).
    {"task_host", :hosted, :conformance,
     "A held command must be appended only with its owner's signature over exactly the bytes held, and only once."},
    {"task_core", :foundation, :conformance,
     "Task transitions must refuse stale versions and preserve signed approval and review requirements."},
    {"proof_bank_core", :foundation, :conformance,
     "A generated proof obligation or implementation candidate must never be represented as verified or activated."}
  ]

  # Existing model files are leads for review. No model has been asserted
  # equivalent to the corresponding current Elixir implementation.
  @model_candidates %{
    "coop_substrate" => "formal/lean/BizKitEventProofs.lean",
    "dispatch" => "formal/lean/BizKitDispatch.lean",
    "agent_ops_store" => "formal/lean/BizKitLeases.lean",
    "dispatch_core" => "formal/quint/dispatch_trip.qnt",
    "licence_core" => "formal/lean/BizKitLicenceCoreVerification.lean",
    "entitlement_core" => "formal/lean/BizKitEntitlementCoreDelivery.lean",
    "membership_core" => "formal/lean/BizKitMembershipCoreGate.lean",
    "listing_core" => "formal/lean/BizKitListingCoreProfile.lean",
    "package_core" => "formal/lean/BizKitPackageCoreStandalone.lean",
    "payment_port" => "formal/lean/BizKitPaymentPortCheckout.lean",
    "storefront_core" => "formal/lean/BizKitStorefrontCorePurchase.lean",
    "guidance_core" => "formal/lean/BizKitGuidanceCoreGrant.lean",
    "spruce_goose" => "formal/quint/event_cursor.qnt"
  }

  @type entry :: %{
          required(:id) => String.t(),
          required(:tier) => atom(),
          required(:source) => String.t(),
          required(:requirement) => String.t(),
          required(:method) => atom(),
          required(:model_candidate) => String.t() | nil,
          required(:review_state) => :needs_owner_review
        }

  @spec entries() :: [entry()]
  def entries do
    platform = %{
      id: "biz-kit",
      tier: :platform,
      source: "mix.exs",
      requirement:
        "Business-effect admission, scope and financial authority must remain with their existing domain owners.",
      method: :conformance,
      model_candidate: "formal/lean/BizKitBundles.lean",
      review_state: :needs_owner_review
    }

    apps =
      Enum.map(@applications, fn {id, tier, method, requirement} ->
        %{
          id: id,
          tier: tier,
          source: "apps/" <> id <> "/mix.exs",
          requirement: requirement,
          method: method,
          model_candidate: Map.get(@model_candidates, id),
          review_state: :needs_owner_review
        }
      end)

    [platform | apps]
  end

  @doc """
  Compile draft requirements for every installed first-party/legacy app.
  All outputs remain *unverified* and *inert*, regardless of compiler success.
  """
  @spec compile_all() :: {:ok, [map()]} | {:error, term()}
  def compile_all do
    Enum.reduce_while(entries(), {:ok, []}, fn entry, {:ok, acc} ->
      case ProofBankCore.compile(candidate(entry)) do
        {:ok, blueprint} ->
          enriched =
            Map.put(blueprint, :portfolio, %{
              schema: @catalog_version,
              tier: entry.tier,
              source: entry.source,
              model_candidate: entry.model_candidate,
              review_state: entry.review_state,
              formal_equivalence: :not_established,
              deployment_conformance: :not_established
            })

          {:cont, {:ok, [enriched | acc]}}

        {:error, reason} ->
          {:halt, {:error, {entry.id, reason}}}
      end
    end)
    |> case do
      {:ok, compiled} -> {:ok, Enum.reverse(compiled)}
      error -> error
    end
  end

  @spec candidate(entry()) :: map()
  def candidate(entry) do
    %{
      id: entry.id,
      revision: 1,
      title: "Biz-kit internal assessment: " <> entry.id,
      idea: "Review existing application guarantees before external app generation.",
      answers: [
        %{
          id: "A-1",
          question: "What important guarantee should domain owners review?",
          answer: entry.requirement
        }
      ],
      requirements: [
        %{id: "R-1", statement: entry.requirement, kind: :invariant, answer_ids: ["A-1"]}
      ],
      obligations: [
        %{
          id: "O-1",
          claim: "Establish: " <> entry.requirement,
          method: entry.method,
          requirement_ids: ["R-1"]
        }
      ],
      capabilities: []
    }
  end

  @doc """
  Verify declared app coverage against a checked-out Biz-kit umbrella.
  A new/removed app fails closed until its baseline is reviewed and updated.
  Does not assert any mathematical or runtime property.
  """
  @spec audit_repo(Path.t()) :: {:ok, map()} | {:error, term()}
  def audit_repo(root) when is_binary(root) do
    apps_dir = Path.join(root, "apps")

    if File.dir?(apps_dir) do
      actual =
        apps_dir
        |> Path.join("*/mix.exs")
        |> Path.wildcard()
        |> Enum.map(&Path.basename(Path.dirname(&1)))
        |> Enum.sort()

      expected =
        @applications
        |> Enum.map(&elem(&1, 0))
        |> Enum.sort()

      added = actual -- expected
      removed = expected -- actual

      if added == [] and removed == [] do
        {:ok,
         %{
           catalog: @catalog_version,
           app_count: length(actual),
           platform_count: 1,
           owner_review_pending: length(actual) + 1,
           verified: 0,
           activated: 0
         }}
      else
        {:error, {:inventory_drift, %{unregistered_apps: added, missing_apps: removed}}}
      end
    else
      {:error, :missing_umbrella_apps_directory}
    end
  end

  def audit_repo(_root), do: {:error, :invalid_repo_root}
end
