# User flows across the biz-kit hosts

Derived from the routers, LiveViews, desktop panels and Mix/release tasks at
`30da993`. Each node names the route or command that implements it; state
machines are the ones the cores enforce. Health and diagnostic routes are
omitted. Rendered copies (SVG, PNG) are in [`user-flows/`](user-flows/).

## 0. Overview: actors → surfaces → ledger

```mermaid
flowchart LR
  classDef actor fill:#fff4d6,stroke:#b88a00
  classDef host fill:#e6f0ff,stroke:#3a66b0
  classDef core fill:#eef7ee,stroke:#3f8a3f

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
  START --> LOGIN["GET /login ?lang=fr · ar · en"]
  LOGIN -->|POST /login token or TOTP code| OK{valid?}
  OK -- no --> LOCK[refused; TOTP lockout doubles 1 min → 1 day] --> LOGIN
  OK -- yes --> J[GET /journal]

  J --> E[GET /ecriture] -->|POST /ecriture| J
  J -->|POST /journal/:seq/contrepasser| J
  J --> R[GET /recettes] -->|POST /recettes/:seq/comptabiliser| J
  J --> GL[GET /grand-livre]
  J --> PC[GET /plan-comptable]
  J --> BAL[GET /balance]
  J --> TVA[GET /tva · G50]
  J --> ET[GET /etats<br/>bilan, compte de résultat] -->|POST /cloture| ET
  J --> P[GET /pieces/:hex<br/>pièce justificative]
  J -->|POST /logout| LOGIN
```

## 2. Procurement coordinator (`procurement_host`)

```mermaid
flowchart TD
  L[GET /login] -->|POST /login coordinator token| Q{credential active?}
  Q -- no --> L
  Q -- yes --> REQ[GET /requests]
  REQ <--> ORD[GET /orders<br/>quotes and orders]
  REQ <--> OPS[GET /operations<br/>operations and evidence]
  REQ --> D[GET /requests/:id]
  D -->|POST /requests/:id/:action<br/>expected_version + command_id| ADM{admitted?}
  ADM -- yes --> D
  ADM -- "no (stale / invalid / unauthorised)" --> R409[409: reload before retry] --> D
  D -->|POST /requests/:id/dispatch| DSP[[dispatch: procurement-dispatch work]]
  DSP --> D
  any[any page] -. session invalid .-> L
```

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
  subgraph Manager["Manager (device grant, signed two-step)"]
    DG[GET /api/device-grants/:device] --> DGP[POST …/:device prepare] --> DGS[POST …/:device/:id submit]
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
  A[GET /auth/:provider/login<br/>or /native/login] --> CB[GET /auth/:provider/callback] --> TK[POST /auth/token] --> ME[GET /auth/me]
  ME --> APP[GET /app · /operations · /operations/knowledge]
  APP --> FEED[GET …/projects/:p/feed · /tasks · /hierarchy · /access]
  FEED --> TV[GET /tasks/:task_id · /view · /dependencies · /evidence]
  APP --> AST[GET/POST /api/v1/assistant]

  subgraph Held["Prepare → sign → submit (every write)"]
    PREP[POST …/X  → held_id + payload to sign] --> SIGN{device key signs} --> SUB[POST …/X/:held_id]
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
  H([Home member]) --> FJ[GET /feed.json · /member.json]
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
