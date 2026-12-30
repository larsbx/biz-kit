# User flows across the biz-kit hosts

Derived from the routers, LiveViews, desktop panels and Mix/release tasks at
`9223597` (after the shared-console refactor, #565). Each node names the route
or command that implements it; state machines are the ones the cores enforce.
Health and diagnostic routes are omitted. Steps drawn in green go through a
shared building block, named in the node; [section 8](#8-shared-building-blocks)
maps each block to the hosts that use it. Rendered copies (SVG, PNG) are in
[`user-flows/`](user-flows/).

## 0. Overview: actors → surfaces → ledger

```mermaid
flowchart LR
  classDef actor fill:#fff4d6,stroke:#b88a00
  classDef host fill:#e6f0ff,stroke:#3a66b0
  classDef core fill:#eef7ee,stroke:#3f8a3f
  classDef shared fill:#e3f5e8,stroke:#2e7d4f,stroke-dasharray:4 3

  ACC([Accountant]):::actor
  COORD([Procurement coordinator]):::actor
  CUST([Restaurant customer]):::actor
  KIT([Kitchen staff]):::actor
  RMGR([Restaurant manager]):::actor
  DISP([Dispatcher / ops]):::actor
  PART([Partner at a stop]):::actor
  DRV([Driver, mobile]):::actor
  MEM([Cooperative member / admin]):::actor
  BUY([Package buyer / peer node]):::actor
  OPR([Operator, desktop]):::actor

  SCF[scf_host<br/>console + JSON API + MCP]:::host
  PROC[procurement_host<br/>operator console]:::host
  REST[restaurant_host<br/>LiveView storefront + board]:::host
  DSP[dispatch<br/>portal + /v1 API]:::host
  TASK[task_host<br/>/auth, /app, /api/v1]:::host
  SF[storefront_core / storefront_host<br/>package storefront]:::host
  FED[federation_service<br/>WebFinger, outbox, inbox, /market]:::host
  DESK["desktop (Tauri)<br/>panels"]:::host

  CON{{BizKit.Console<br/>credential · session · headers}}:::shared
  CMD{{CoopSubstrate.Commands + Wire<br/>prepare → sign → submit}}:::shared
  LOG[(coop_substrate<br/>signed append-only Log)]:::core

  ACC --> SCF
  COORD --> PROC
  CUST --> REST
  KIT --> REST
  RMGR --> REST
  DISP --> DSP
  PART --> DSP
  DRV --> DSP
  MEM --> TASK
  BUY --> SF
  BUY --> FED
  OPR --> DESK

  DESK -. Orders panel .-> REST
  DESK -. Operations panel .-> TASK
  DESK -. Dispatch panel .-> DSP
  DESK -. Procurement panel .-> PROC
  PROC -- "dispatch request" --> DSP
  REST -- "delivery handoff" --> DSP
  SF -. "home to home: /feed.json, /member.json" .-> SF

  SCF -. sign-in .-> CON
  PROC -. sign-in .-> CON
  REST -. manager writes .-> CMD
  TASK -. every write .-> CMD
  CMD --> LOG

  SCF --> LOG
  PROC --> LOG
  REST --> LOG
  TASK --> LOG
  DSP --> LOG
```

## 1. Accountant — SCF console (`scf_host`, port 4090)

```mermaid
flowchart TD
  subgraph Setup["One-time, server stopped (release eval)"]
    M[ReleaseTasks.migrate] --> S[ReleaseTasks.setup<br/>prints console + API token once]
    S -.lost token.-> RT[rotate_tokens]
    S -.optional.-> TOTP[enroll_totp]
  end
  S --> START[scf start]
  classDef shared fill:#e3f5e8,stroke:#2e7d4f
  START --> LOGIN["GET /login ?lang=fr · ar · en"]
  LOGIN -->|POST /login token or TOTP code| OK{"valid?<br/>Console.Credential.matches?"}:::shared
  OK -- no --> LOCK[refused; TOTP lockout doubles 1 min → 1 day] --> LOGIN
  OK -- yes --> OPEN["Console.Session.open<br/>grant · expiry · credential"]:::shared --> J[GET /journal]
  J -. "every page: Console.Session.check" .-> CHK{live?}:::shared
  CHK -- "no (expired, grant or credential changed)" --> LOGIN

  J --> E[GET /ecriture] -->|POST /ecriture| J
  J -->|POST /journal/:seq/contrepasser| J
  J --> R[GET /recettes] -->|POST /recettes/:seq/comptabiliser| J
  J --> GL[GET /grand-livre]
  J --> PC[GET /plan-comptable]
  J --> BAL[GET /balance]
  J --> TVA[GET /tva · G50]
  J --> ET[GET /etats<br/>bilan, compte de résultat] -->|POST /cloture| ET
  J --> P[GET /pieces/:hex<br/>pièce justificative]
  J -->|"POST /logout · Console.Session.close"| LOGIN
```

Every response carries `Console.Response.lockdown`: no-store, nosniff,
no-referrer and a strict CSP.

## 2. Procurement coordinator (`procurement_host`)

```mermaid
flowchart TD
  classDef shared fill:#e3f5e8,stroke:#2e7d4f
  L[GET /login] -->|POST /login coordinator token| Q{"credential active?<br/>Console.Credential.matches?"}:::shared
  Q -- no --> L
  Q -- yes --> OPEN["Console.Session.open"]:::shared --> REQ[GET /requests]
  REQ <--> ORD[GET /orders<br/>quotes and orders]
  REQ <--> OPS[GET /operations<br/>operations and evidence]
  REQ --> D[GET /requests/:id]
  D -->|POST /requests/:id/:action<br/>expected_version + command_id| ADM{admitted?}
  ADM -- yes --> D
  ADM -- "no (stale / invalid / unauthorised)" --> R409[409: reload before retry] --> D
  D -->|POST /requests/:id/dispatch| DSP[[dispatch: procurement-dispatch work]]
  DSP --> D
  any[any page] -. "Console.Session.check fails" .-> L
  REQ -->|"POST /logout · Console.Session.close"| L
```

The same `BizKit.Console` rules as the SCF console: one credential check, one
session binding, one set of response headers.

Request lifecycle enforced by `CommerceCore.MerchantPilot.Workflow`:

```mermaid
stateDiagram-v2
  [*] --> requested: request
  requested --> qualified: qualify
  requested --> requested: post_bounty
  qualified --> qualified: quote / sourced_quote / post_bounty
  qualified --> accepted: accept(quote_id, revision)
  accepted --> fulfilled: fulfill (or dispatch delivered)
  fulfilled --> fulfilled: confirm_bounty / bounty_payment_evidence
  accepted --> disputed: dispute
  fulfilled --> disputed: dispute
  requested --> cancelled: cancel
  qualified --> cancelled: cancel
  accepted --> cancelled: cancel
  accepted --> accepted: payment_evidence
  fulfilled --> fulfilled: payment_evidence
  disputed --> disputed: payment_evidence
  fulfilled --> [*]
  cancelled --> [*]
  disputed --> [*]
```

## 3. Restaurant (`restaurant_host`)

```mermaid
flowchart TD
  classDef shared fill:#e3f5e8,stroke:#2e7d4f
  subgraph Customer
    SF["/ StorefrontLive"] -->|add / remove / gift| SF
    SF -->|name| SF
    SF -->|place| PL[order placed<br/>whole-basket stock hold]
    SF --> AL["/auth/login → /auth/callback"]
    AL --> AO["/account/orders AccountLive"]
    AO -->|POST /auth/logout| SF
  end
  subgraph Kitchen
    PAIR[GET /board/pair/:board/:secret] --> BL["/board BoardLive"]
    BL -->|act start_preparing| BL
    BL -->|act mark_ready| BL
  end
  subgraph Manager["Manager (device grant, signed two-step: CoopSubstrate.Commands + Wire)"]
    DG[GET /api/device-grants/:device] --> DGP["POST …/:device prepare<br/>Commands.hold → Wire.held"]:::shared --> DGS["POST …/:device/:id submit<br/>Wire.signature → Commands.submit"]:::shared
    DGS --> MG[POST /api/restaurant-management/:op → /:op/:id]
    DGS --> CAT[POST /api/restaurant-catalog/products → /:id]
    DGS --> STK[POST /api/restaurant-stock → /:id]
    DGS --> MENU[GET /api/restaurant-menu]
    CLI[[mix restaurant.grant / .manage / .catalog / .stock]] -.same commands.-> MG
  end
  PL --> BL
  BL -->|ready, delivery order| DEL[signed handoff API<br/>POST /api/restaurant-delivery · /work] --> DSPX[[dispatch]]
```

Order lifecycle (`OrderCore.Lifecycle`, restaurant stages `preparing`, `ready`):

```mermaid
stateDiagram-v2
  [*] --> placed
  placed --> accepted: accept (admin, staff)
  accepted --> preparing: start_preparing
  preparing --> ready: mark_ready
  ready --> completed: complete (not delivery)
  ready --> dispatched: dispatch (delivery)
  dispatched --> completed
  dispatched --> failed
  placed --> cancelled
  accepted --> cancelled
  preparing --> cancelled
  ready --> cancelled
  completed --> [*]
  cancelled --> [*]
  failed --> [*]
```

## 4. Dispatch (`dispatch`)

```mermaid
flowchart TD
  subgraph Portal["Web portal"]
    LG[GET /login] -->|POST /session| SR[GET /select-role] -->|POST /select-role| ROLE{role}
    ROLE -- operations --> OP[GET /operations]
    OP --> MAP["/operations/map<br/>+ locations stream"]
    OP --> LD["/operations/loads/:load_id"]
    OP --> PT["/operations/participants/:id · /drivers/:id"]
    OP --> RR["/ui/restaurant-receipts"]
    RR -->|POST| RR
    OP --> SET["/settings/users"]
    SET -->|"POST assignments · :id/revoke"| SET
    ROLE -- partner --> PL[GET /loads] --> PLD["/loads/:load_id"]
    PL --> PS["/partner/stops/:stop_id"]
    PS -->|POST readiness-events / document-references / proposals| PS
    OP -->|DELETE /session| LG
  end
  subgraph Mobile["Driver app (/v1)"]
    MA[POST /v1/mobile/authorize] --> ML[GET /v1/mobile/login] --> MC[GET /v1/mobile/callback] --> MT[POST /v1/mobile/token]
    MT --> DE[POST /v1/me/device-enrolment] --> DP[POST …/:id/proof]
    DP --> AS[GET /v1/me/assignments]
    AS --> ST[POST /v1/me/status-events]
    AS --> LC[POST /v1/me/location-consents] --> LS[POST /v1/me/location-samples:batch]
    LC -->|revoke| LCR[POST …/:consent_id/revoke]
    LDm[GET /v1/me/location-demand stream] -.asks for samples.-> LS
    AS -->|DELETE /v1/mobile/session| MA
  end
  subgraph API["Operations API (/v1/operations)"]
    C[POST /loads] --> AD[POST /loads/:id/stops] --> PLN[POST /loads/:id/trips]
    PLN --> TR[POST /trips/:assignment_id/transitions<br/>activate · complete · cancel]
  end
  TR -.assignment.-> AS
```

## 5. Cooperative tasks (`task_host`)

```mermaid
flowchart TD
  classDef shared fill:#e3f5e8,stroke:#2e7d4f
  A[GET /auth/:provider/login<br/>or /native/login] --> CB[GET /auth/:provider/callback] --> TK[POST /auth/token] --> ME[GET /auth/me]
  ME --> APP[GET /app · /operations · /operations/knowledge]
  APP --> FEED[GET …/projects/:p/feed · /tasks · /hierarchy · /access]
  FEED --> TV[GET /tasks/:task_id · /view · /dependencies · /evidence]
  APP --> AST[GET/POST /api/v1/assistant]

  subgraph Held["Prepare → sign → submit (every write): CoopSubstrate.Commands + Wire"]
    PREP["POST …/X → held_id + payload to sign<br/>Commands.hold → Wire.held"]:::shared --> SIGN{device key signs} --> SUB["POST …/X/:held_id<br/>Wire.signature → Commands.submit → Wire.appended"]:::shared
  end
  FEED --> CMD[POST /commands → POST /api/v1/commands/:id]
  TV --> CAN[tasks/:id/cancellation]
  TV --> PRE[tasks/:id/predecessors]
  FEED --> BP[blueprints · blueprints/registrations]
  FEED --> RUN[runs/:run_event_id/readiness]
  FEED --> KN[knowledge/:candidate_id/reviews]
  CMD & CAN & PRE & BP & RUN & KN --> PREP

  subgraph Admin["Chapter administration"]
    EN[GET /enrolments/:code → approval → approval/:id]
    GR[GET /grants/:id → revocation → revocation/:held_id]
    PR[GET /principals/:id → offboarding · chapter_offboarding]
    ADM[GET /chapters/:c/administrators · projects]
  end
  subgraph Devices
    DR[POST …/devices request] --> CH[POST /api/v1/devices/challenges/:id prove] --> DS[GET …/devices/:key_id]
    DS -->|POST …/devices/:id/revocation| DR
  end
  APP -. chapter admin .-> Admin
  Admin -- "approve / revoke / offboard" --> PREP
  SUB -.needs.-> DS
```

## 6. Package storefront and federation

```mermaid
flowchart LR
  B([Buyer]) --> IDX[GET / listing] --> CO[POST /checkout] --> ENT[POST /orders/:id/entitlement] --> V[GET /verify · /keys.json]
  B --> MK[GET /market?q= · /market.json]
  P([Peer node]) --> WF[GET /.well-known/webfinger] --> OB[GET actor/outbox · /outbox/page/n]
  P -->|signed POST| IN[actor/inbox]
  H([Home member]) --> FJ["GET /feed.json · /member.json (cooperative-signed)"]
  CLI[[mix storefront.demo / .home / .local / .peer / .verify]] -.-> IDX
```

Storefront homes find and buy from each other directly, each reading the
other's signed `/feed.json` and `/member.json`. They do not use
`federation_service`: `storefront_host` does not depend on it, and nothing in
it sends listings there.

## 7. Operator desktop (Tauri)

```mermaid
flowchart LR
  APP[desktop shell] --> OPS[Operations<br/>today's work: status · place · hide · reload]
  APP --> ORD[Orders<br/>kitchen board: status · place · hide · reload]
  APP --> DIS[Dispatch<br/>sign in · status · request · sign out]
  APP --> PRC[Procurement<br/>status · open console · save origin]
  APP --> HST[Hosts]
  HST --> HL[Health: disk, memory, failures]
  HST --> SV[Services: start / stop / restart units]
  HST --> SC[Scripts: run with live output]
  HST --> CF[Configs: read → diff → write]
  SV & SC & CF -.preview_command, then confirm.-> RUN[run_on host]
  PRC -.opens.-> PROCW[[procurement_host]]
  ORD -.-> RESTW[[restaurant_host]]
  OPS -.-> TASKW[[task_host]]
  DIS -.-> DSPW[[dispatch]]
```

## 8. Shared building blocks

Which user-facing steps share code, after #565. An arrow from a host means it
uses the block; the flows above name the call at each step.

```mermaid
flowchart LR
  classDef host fill:#e6f0ff,stroke:#3a66b0
  classDef shared fill:#e3f5e8,stroke:#2e7d4f
  classDef core fill:#eef7ee,stroke:#3f8a3f

  subgraph Console["biz_kit_console · BizKit.Console"]
    CR["Credential<br/>matches? · validate!"]:::shared
    SE["Session<br/>open · check · close"]:::shared
    RS["Response<br/>lockdown · redirect · html"]:::shared
  end
  subgraph Commands["coop_substrate · held commands"]
    HO["Commands<br/>hold · submit (5 min, one owner)"]:::shared
    WI["Commands.Wire<br/>held · signature · appended"]:::shared
  end
  subgraph Identity["already shared before #565"]
    DV["Devices · Enrolments<br/>device keys"]:::shared
    LOG[(signed Log)]:::core
  end

  SCF[scf_host]:::host
  PROC[procurement_host]:::host
  REST[restaurant_host]:::host
  TASK[task_host]:::host

  SCF --> CR
  SCF --> SE
  SCF --> RS
  PROC --> CR
  PROC --> SE
  PROC --> RS
  REST --> HO
  REST --> WI
  TASK --> HO
  TASK --> WI
  TASK --> DV
  HO --> LOG
```

Kept separate on purpose: OAuth state handling (session vs cookie, mobile
variant), the four state machines (their guards differ and each is tied to its
own formal model), the desktop's stricter procurement URL check, and the
storefront and federation header sets.

## 9. Membership through the cooperative

Every membership decision starts from the cooperative's Log
([decision](2026-12-22-membership-through-the-cooperative.md)). A vendor is a
member, and paying dues is membership (D3, clarified 2026-12-30). A steward
records dues; the append gate refuses dues for an unknown or ended
membership, malformed dues, or dues that would run past 9999-12-31. A
business's membership is derived from its members' records: only a confirmed
member with dues counts, and several members give the best status. The
cooperative signs the certificate. Hosts only adopt what it grants, and a
local command never depends on membership (M1).

```mermaid
flowchart LR
  MB([Member]) -->|"invite → probation → confirm<br/>(lifecycle events)"| LOG[(Cooperative Log)]
  ST([Steward]) -->|"signs MembershipDuesPaid<br/>member · entity · paid_on · days · grace"| GATE{"append gate"}
  GATE -->|"no membership · ended ·<br/>malformed · past 9999-12-31"| X[refused, nothing persisted]
  GATE -->|"admitted: paid-through extended<br/>from max(paid_on, held) · G7"| LOG
  LOG --> PROJ["Projections.Membership<br/>entity_memberships(chapter, entity)"]
  PROJ --> DER["Cooperative.membership<br/>only a confirmed :member with dues counts<br/>several members: the best status"]
  DER -->|"issue, signed with<br/>the cooperative key"| CERT["MemberCert v2<br/>chapter · entity · actor · key fingerprint<br/>paid_through · grace"]
  DER -->|"adopt/2"| HOSTS["Home · Marketplace · Seller"]
  CERT -->|"member.json + cooperative.json"| INST["Installed home<br/>missing, forged, malformed<br/>or another business's → lapsed"]
  CERT -->|"/member.json · in the signed feed"| PEER["Buyer home<br/>Peers V1–V5"]
  INST --> ADMIT{"admit/3"}
  HOSTS --> ADMIT
  ADMIT -->|local command| OK["always admitted · M1"]
  ADMIT -->|network service| NET["admitted only while active"]
  PEER --> LIFE["see the seller's membership<br/>as the buyer sees it (next)"]
```

### 9b. A seller's membership, as a buyer home sees it

A buyer home trusts a certificate only if the cooperative's key signed it for
that seller and its pinned key (V1). While the seller is active it lists and
sells. In grace it still sells but adds no releases (V3). Once lapsed its
listings are withdrawn (V2). What was bought stays owned: a purchase dated
while the seller was a member installs even after the seller lapses (V4), and
an install is never removed (S4). Early revocation is decided (D3) but not
built; it would stop new listings and sales only.

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Unknown: follow by URL
  Unknown --> Active: certificate verified<br/>cooperative key · names actor · pinned key (V1)
  Unknown --> Refused: no certificate · untrusted key ·<br/>wrong actor · lapsed
  Active --> Grace: past paid_through
  Grace --> Active: renewed certificate,<br/>paid further only (V5)
  Grace --> Lapsed: grace over
  Lapsed --> Active: new certificate
  Active --> Revoked: early revocation<br/>(D3, decided, not built)
  Active: Active · listed and sells, may add releases
  Grace: Grace · listed and sells, no new releases (V3)
  Lapsed: Lapsed · listings withdrawn, no new sales (V2)
  Revoked: Revoked · no new listings or sales
  note right of Lapsed
    V4: a purchase dated while the seller
    was a member, and not after today,
    still installs. An install is never
    removed (S4, owned for good).
  end note
```
