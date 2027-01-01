# Conformance vectors (`biz-kit.vectors.v2`)

A vector file records histories of an obligation's executable Lean model: the
events, the verdict and state change after each, and the final state. Three
checkers read the same bytes: the Lean kernel (the vectors are what the model
computes), Quint (along the model edges) and ExUnit (the real code agrees).
This directory holds the format, its self-test, the shared Elixir reader and
the drivers.

## Text

UTF-8, one record per line, tokens separated by single spaces, every line ended
by a newline. A line starting with `#` is a comment. Any other text (an empty
line or token, a tab, a carriage return) is an error: `BizKitVectors.tokenize`
rejects it, so no reader can see different tokens. Tokens are whole literals.

## Records

```
alpha <instance> <event tokens>         probe alphabet of each instance, in canonical order
code <c> <verdict tokens>               one per verdict class; <c> is one token, distinct per class
vector <id> <guarded|control> <init> <instance>
pre <event tokens> => <verdict tokens>  unfenced: an appender without the fence
step <event tokens> => <verdict tokens> judged in the vector's mode
+ <line>                                a line the step added to the rendered state
- <line>                                a line the step removed
probe <c> <c> …                         the fenced verdict of every alphabet event here
inv <true|false> …                      the spec's propositions at the final state
<line>                                  the final state, one line each, in any order
end
```

The file starts with exactly the spec's header: its `alpha` lines, then its
`code` lines. Then come one or more `vector … end` blocks. A `pre` or `step`
line owns the `+`, `-` and `probe` lines after it, which describe the state
after the step; `probe` lists one code per `alpha` line of the vector's
instance, in order, and the header's `code` lines read it back to verdict
tokens. A guarded vector judges `step` lines with the fence and `pre` lines
without it; a control vector judges both without it. Probes always use the
fence, as the code's judge does.

The comment lines before the header name the obligation and spec, the generator
and its plan; the key fence's coop file adds its instance table, `# dispatcher
<instance> <x> tenant=<t> key_id=<i>`, which its adapter reads.

## The generator

Every committed file is a `BizKitVectors.Link`, an entry of `links` in
`formal/lean/FormalVectorsMain.lean` that `formal_vectors gen <ob>` writes: its
spec, the events offered at each instance and state, its initial states and its
parts after the exhaustive depth 1 at `I0`. A `walks` part draws its walks from
`mkStdGen 1`, the draws S1's seeded walks make too (`seededWalk`); a `cover`
part draws nothing: from the initial states it takes the shortest path of
accepted fenced steps to each presence class no initial state is in, and the
generator fails unless it reaches exactly the number of classes the part names.
Hooks give a link its twin pairs, its table comment lines, and the presence
classes a `cover` part reads; the verdicts it accepts are the spec's
(`VectorSpec.accepts`), which S1's projection rule reads too. `gen` exits 1 on
any error of `BizKitVectors.Link.text`, whose docstring gives their sources.
`BizKitVectorsSelfTest.ToySpec` pins a whole toy file through every kind of
part, and `coverHolds` checks `cover` against every accepted run of two toys.

## What the kernel checks

`BizKitVectors.checkAll spec lines` is proved `by decide +kernel`, where
`lines` is `vector_lines% "<file>"` (`formal/lean/BizKitVectorFile.lean`).
A large file is checked in parts instead: `vector_parts% "<file>" n` splits it
into the header and runs of `n` whole vectors (`BizKitVectors.parts`, which
`flatten_parts` shows are the file's lines), `check_parts` proves `checkPart` of
each run by its own `decide +kernel`, one kernel check and so one set of kernel
caches each, and `checkAll_of_parts` gives `checkAll` of the whole file.
`checkAll_sound` states what that establishes: the file is `spec.header` and
then at least one vector; the header's codes are distinct; and in each vector
every verdict, each step's set of `+` and `-` lines, every probe, the `inv`
line and the final state are what `spec` computes from the vector's initial
state. The vector id is not checked. These theorems rest on `propext` and
`Quot.sound` only.

The kernel checks a term, not the file: `vector_lines%` and `vector_parts%`
(`formal/lean/BizKitVectorFile.lean`, the only meta code these theorems depend
on) are trusted to build that term from the file's bytes, reading and
tokenizing it and, for `vector_parts%`, splitting it into runs of whole vectors.

The kernel compares string literals cheaply and builds strings slowly, so a
spec returns literal tokens, and the format never needs a token to be split or
joined. That is why a probe is one token per event, and why alphabet lines carry
no index, unlike the draft format of the design.

## Replaying against the code

`formal_vectors.ex` is the canonical Elixir reader and driver; `sync_reader.sh`
copies it, byte for byte, to `apps/<app>/test/formal/` of every app whose
obligation replays vectors (`--check` only compares). An app's test implements the
`FormalVectors.Adapter` behaviour and calls `FormalVectors.replay(path, adapter)`
after `require FormalVectors`: one ExUnit test per vector. The adapter builds
envelopes (`gamma`), reads them back (`alpha_event`), reads the gate (`alpha`),
names the code's results (`rho`) and drops ghost lines (`pi`); it calls the code's
`judge` and `fold` and never decides a verdict. It names the code's production
type inventory (`types`) and the envelope type of each frame event `frame <f>`,
the f-th of `frame_types`. The driver owns every comparison, and tags each
failure with its check:

| Tag | Check |
| --- | --- |
| `[SEC]` | the adapter reads every envelope it built back as its event |
| `[VC_T]` | at a fenced step, the code's verdict is the model's, never `unexpected`, and the code admits exactly when the model does (FD) |
| `[ST]` | the gate's observable state is the model state's, at genesis and after every step |
| `[VC_P]` | at a probed state, the code's verdict on every alphabet event is the model's |
| `[FR]` | the code admits a frame event (verdict `frame`), fenced or not, whose type folds into the gate, and its fold changes nothing observable |

The model state after each step is the final state with the later steps' deltas
undone, so the file needs no initial state. A `pre` step, and every step of a
control vector, folds when the model's verdict is `ok`: the code has no unfenced
judge to ask. The reader applies the tokenizer's rules above and rejects any
record outside the format. `elixir formal/vectors/formal_vectors_test.exs` runs
the driver on `toy.vec` through a toy adapter (`toy_adapter.exs`), and requires
each check to refute the fault planted for it, and a suite to write its receipt
only when every vector passed.

A replay checks the code on the file's histories only, on the envelopes its
adapter builds, at the file's instances, one event after another in memory:
it says nothing of other histories or inputs, of concurrency or of
persistence. The reader and driver, and the adapter, are trusted; the adapter
is mutation-tested and decides no verdict.

## Levels

A vector link lifts its obligation to `conformant` in `formal/registry.json`
when its Lean twin agrees with its Quint model (`agreed`), its model is
`faithful` or `abstracted`, its test calls `FormalVectors.replay(<path>,
<adapter>)` on the file, the file is fresh and kernel-checked within its
budget, a receipt at the head meets the registry's minimums, its mutant file
has a killed code mutant for every guard and at least three killed adapter
mutants, `[VC_T]` kills the code mutant that enforces each listed vacuous
conjunct, and, for a gate of several event types, the type inventory is
reviewed (`types_reviewed_sha256`); and to `boundary` when its `surface` names
a production admission boundary, `Validity.check/2` with
`AdmissionGate.handle_event/2`. The audit computes the level from the registry,
the test and the mutant file (`scripts/formal_registry.py`); the `vectors`,
`conformance` and `mutation` jobs of `formal-coverage.yml` check the rest at
the head. The key fence's coop link is at `boundary`, its restaurant link at
`conformant`.

## Receipts

With `BIZKIT_FORMAL_RECEIPTS=<dir>` the replay writes `<dir>/<obligation>.tsv`
when the suite ends with every test run and passed (`BIZKIT_FORMAL=1` without
the directory is an error). It is tab-separated `key value` lines: `obligation`,
`head` (`git rev-parse HEAD`, else `GITHUB_SHA`), `vectors_sha256`, `vectors`,
`steps` (the file's `step` and `pre` records together), `probe_states`,
`verdict <class> <count>` for each class on fenced steps, `frames` (the steps of
verdict `frame`), `frame_type <type> <count>` for each of the adapter's
`frame_types` in order (its `frame <f>` steps), and `types_sha256`, the sha256
of the adapter's sorted type inventory joined by newlines (TY).
`scripts/formal_registry_audit.py --check-receipts <dir> --head <sha>
[--obligations <ids>]` compares each receipt with the registry: its head,
the committed file's sha256, the minimum vectors, steps, probe states and
verdict classes, the registry's `frame_types` in order with at least two frame
events each and every frame event of one of them, and the reviewed type
inventory.

## Drivers

`check.sh [--replay] <obligation id>...` requires each obligation's generator to
write the same bytes twice and its committed file to be byte-identical to them,
then builds the kernel check modules, whose theorems may rest on `propext` and
`Quot.sound` only, as `checkAll_sound` does: no `Classical.choice`. Each module is
built after its imports, within the sum of the `max_kernel_seconds` of every
link it checks (a link's `budget_override`, else the registry's budget):
`BizKitKeyFenceCheck` checks both key fences within 150 s + 60 s,
`BizKitDispatchCoreLastMileCheck` the last mile within 60 s, and
`BizKitGroupBuyCoreBindingCheck` the binding round within 60 s. The budget
binds an unbuilt module, as in the `vectors` job, which keeps no `.lake`: a
module already built takes no time. Each such
theorem must state `checkAll <spec> (vector_parts% "<file>" 50).flatten = true`,
`<spec>` named by the file's first line: a pin compiled against its module, so
the theorem covers every vector of the committed file under the header's spec.
Then the kernel must refute three copies of each committed file, its first
fenced verdict flipped to another class of its header, its first delta line
dropped, its last `end` cut: each control proves `checkAll <spec> <copy> =
false` by `decide +kernel`. `--replay` adds `leanchecker --fresh` on
`BizKitConformance`, which imports every vector library of
`formal/lean/proof_ci.py`: none is a default target, so no CI shard replays one.
`test_tools.py` runs this mode and `sync_reader.sh` against a fake `lake`.

## The key fence's files

`formal_vectors gen coop_substrate.key_fence` and `gen restaurant_core.key_fence`
write `apps/coop_substrate/test/fixtures/formal/key_fence.vec` and
`apps/restaurant_core/test/fixtures/formal/key_fence.vec`, from
`BizKitKeyFence.Conformance.coopSpec` and `restaurantSpec`
(`formal/lean/BizKitKeyFenceVectors.lean`): `P` at ι₀ (`I0`) and ι₁ (`I1`). The
first line names the obligation and the spec, the second the generator, the
third the composition, each part made as the generator's section says: depth 1,
every event from each initial state (`plain`, and for the coop link `seeded`,
Quint's `PRE_FENCE`) alone, fenced and unfenced; then `walks` parts: walks of 12
events, every third probed after one of its steps; control walks; walks after 12
unfenced events; walks at ι₁, each of the coop link's with a pair of claims the
code tells apart by an ι₁ atom (two operator ids, two key ids of one tenant's
dispatchers), by its SCF accountant's holder (two accountant ids in one entity,
one accountant id in two entities) or by its catalog holder (two merchants'
catalog grants on one key). The generator fails if a required verdict class
occurs on no fenced step; a `pre` step or a control vector's step does not
count.

The coop link replays every event kind of `P` and probes all but the frames
(`frame 0`, `frame 1`: `RestaurantMenuPublishedV1` and
`ProcurementBusinessEnrolledV1`, its adapter's and its registry's `frame_types`,
which fold into the gate and which the fence does not read). The restaurant link
replays role declarations on free slots, role revocations of declared ones,
grants and grant revocations; it probes the grant events, which
`Admission.check/2` judges in every state. Event tokens: `declare c s k`,
`revoke_role c s`, `device c m i k`, `dispatch c m i k t`, `revoke_grant c m i`,
`dispatcher c k x`, `route c p k on|off`, `operator c p o k on|off`, `accountant
c e a k on|off` (an SCF accountant grant of accountant id `a` in entity `e`; the
coop link's instances hold entities e1 and e2, accountant a1 at ι₀ and a1 and a2
at ι₁, and its adapter opens each entity's book in both chapters at genesis),
`catalog c n k on|off` (a `CommerceCatalogGrantedV1` of merchant `n`; merchant
n1 at ι₀, n1 and n2 at ι₁). State lines: `k <chapter> <key> <holder> <slot>
fresh|seed`, a holder or slot with atoms written as a token each (`route c1`,
`dispatcher x1`, `operator c2`, the holder `accountant a1` and its slot
`accountant e1 a1`, the holder and slot `catalog n1`), `r grant <chapter>
<merchant> <key id> <key> device|dispatch <tenant>|-`, `r role <chapter> <slot>
<key>`, `x revoked <chapter> <merchant> <key id>`; the ghosts `d <chapter>
<slot>` (deactivated), `kx` and `rx <chapter> <key>` (revoked role keys of `K`
and `R`), the `fresh|seed` token and `inv`, which an adapter's `pi` drops. The
restaurant link's state is `R`'s and the revoked grants. Its adapter judges a
grant or its revocation by `Admission.check/2` and a role declaration by
`Admission.role_key_conflicts/3`; role keys are the gate's environment, which
its `fold` writes from the role events and its `pi` drops (`r role` lines), and
it admits a role revocation, which no RestaurantCore function judges. The `inv`
line is `K.Obligation` and `R.Obligation` of the final state.
`formal/lean/BizKitKeyFenceCheck.lean` checks both files in parts of 50 vectors,
in 152 s for both (measured alone; 146 s for the files before the catalog
grants, on the same machine); one declaration per file took 13.5 GB when the
files were first committed.

## The last mile's file

`formal_vectors gen dispatch_core.last_mile` writes
`apps/dispatch_core/test/fixtures/formal/last_mile.vec` from
`BizKitDispatchCoreLastMile.Conformance.lastMileSpec`
(`formal/lean/BizKitDispatchCoreLastMileVectors.lean`): `P`, the shape of
`DispatchCore.LastMile.apply/4` with refs as tokens, at one instance, `I0`, from
`plain` (`LastMile.new/2`). Its third line names the composition, each part made
as the generator's section says: depth 1, each event a walk chooses from the
initial state alone, fenced and unfenced; a `walks` part, 128 walks of 20
events, 64 of their steps probed on the whole alphabet; and a `cover` part, the
shortest admitted path, of at most 7 events, to each of the 29 presence classes
(the phase, the cancel request, `held?` and the exception ref). A walk chooses
among the events of the alphabet `P` admits at its state and a sample of
refusals (one event per envelope check, every producer's resend, a map without
an id, and dispatch's `:cancel_confirmed`, dispatch's `:picked_up` without a
reference and commerce's `:ready`), so that it moves on about one step in five:
524 of the walks' 2,560 steps are admitted. Every vector is guarded but
depth 1's control half, at the initial state, where the fence cannot yet differ:
`LastMile` has no unfenced appender to fold a step the fence refuses, so the
file has no control walks and no walks after unfenced events. The generator
fails if a verdict class occurs on no fenced step.

Event tokens: `send own|other id|noid current|stale <producer> <op>` (a fresh
event, of the state's merchant or not, with an id or without one, at the
state's version or not; the producer `commerce`, `dispatch` or `observer`; the
op `ready`, `picked_up`, `exception`, `resolved` or `delivered`, each with its
reference or `nil`, `cancel`, `cancel_confirmed` or `uncertain`; the references
`p1`, `x1`, `x2` and `d1`), `resend own|other <producer>` (the last admitted
event again, under its id, of the state's merchant or not; with none admitted,
a map without an id), and `malformed` (a map without an id or a version). The
alphabet is every producer's every op as a fresh, current event of the state's
merchant; the envelope refusals in `apply/4`'s order, each alone and with every
later flag also wrong; every resend; and `malformed`. Verdict tokens: `ok`
(`{:ok, _, :accepted}`), `duplicate` (`{:ok, _, :duplicate}`) and the error
atoms of `apply/4`. State lines: `phase`, `pickup_ref`, `delivery_proof_ref`,
`exception_ref`, `cancel_requested?`, `held?`, `version` (the events admitted),
`seen <k> <producer> <op>` for each admitted event, `k` its admission index and
expected version, and the ghosts `pickedUp` and `delivered` of `M`, which
`sproj` reads from `seen` and the adapter's `pi` drops. The `inv` line is
`M.Obligation` of the state's projection. S1 runs every distinct edge the
projections of the file's steps traverse.
`formal/lean/BizKitDispatchCoreLastMileCheck.lean` checks the file in parts of
50 vectors, in 19 s (measured alone).
`apps/dispatch_core/test/formal/last_mile_vectors_test.exs` replays it through
`LastMile.apply/4`, one test per vector: its adapter builds each event map, a
fresh id per step (a probe's own), reads the map and the struct back, judges
`{:ok, _, :accepted}` admitted and folds the returned struct, and names every
other outcome by a fixed table: `duplicate` for `{:ok, gate, :duplicate}` with
the struct unchanged, else the error atom. It has no frame types.

## The binding round's file

`formal_vectors gen group_buy_core.binding` writes
`apps/group_buy_core/test/fixtures/formal/binding.vec` from
`BizKitGroupBuyCoreBinding.Conformance.bindingSpec`
(`formal/lean/BizKitGroupBuyCoreBindingVectors.lean`): `P`, the shape of
`GroupBuyCore.BindingRound.apply/4` at the instance offer (capacity 3, the first
tier's minimum 2) and `now`, with buyers and pledge ids as tokens, at one
instance, `I0`, from `plain` (`BindingRound.new/2`). Its third line names the
composition, each part made as the generator's section says: depth 1, each event
a walk chooses from the initial state alone, fenced and unfenced; a `walks`
part, 128 walks of 20 events, 64 of their steps probed on the whole alphabet;
and a `cover` part, the shortest admitted path, of at most 3 events, to each of
the 22 presence classes (each buyer bound at activation, pledged, or neither). A
walk chooses among the events of the alphabet `P` admits at its state and the
events of a sample it refuses there (each buyer's own pledge and own withdrawal,
one event per envelope check and per pledge check alone, a's pledge under b's
id, a's withdrawal of b's pledge, every buyer's resend, a's other resend and an
empty map): 356 of the walks' 2,560 steps are admitted. Every vector is guarded
but depth 1's control half, at the initial state, where the fence cannot yet
differ: `BindingRound` has no unfenced appender to fold a step the fence
refuses, so the file has no control walks and no walks after unfenced events.
The generator fails if a verdict class occurs on no fenced step.

Event tokens: `send <actor> id|noid exact|loose current|stale <command>` (a
command under a fresh id or an empty one, with exactly its op's keys or one
more, at the state's version or one past it), the command `pledge <buyer> <id>
ev|noev ok|below|nocap live|expired valid|invalid` (the pledge's buyer and id,
an evidence ref or a blank one, a price ceiling at the first tier's price, below
it or none valid, an expiry after `now` or at it, the offer's revision or
another) or `withdraw <buyer> <id> ev|noev`; the buyers `a` to `d` and the ids
`pa` to `pd`; `resend <actor> same|other` (the last admitted command again,
under its id, or with another evidence ref; with none admitted, a map without
an id); and `malformed` (an empty map). The alphabet is every buyer's own pledge
and own withdrawal; the envelope refusals in `apply/4`'s order and the pledge
refusals in `transition/4`'s, each alone and with every later check also
failing; a's pledge under b's id, valid and not; a's withdrawals of b's pledge,
under another id and without evidence; every resend; and `malformed`. Verdict
tokens: `ok` (`{:ok, _, :accepted}`), `duplicate` (`{:ok, _, :duplicate}`) and
the error atoms of `apply/4`. State lines: `activated`, `version` (the commands
admitted), `pledges <buyer> <id>` for each pledge held, `seen <k> <actor>
<command>` for each admitted command, `k` its admission index and expected
version, and the ghost `boundAtActivation <buyer> <id>`, the pledges the
activating quote covered, which `sproj` reads and the adapter's `pi` drops. The
`inv` line is `M.Obligation` of the state's projection. S1 runs every distinct
edge the projections of the file's steps traverse.
`formal/lean/BizKitGroupBuyCoreBindingCheck.lean` checks the file in parts of 50
vectors, in 13 to 22 s (measured alone).
`apps/group_buy_core/test/formal/binding_vectors_test.exs` replays it through
`BindingRound.apply/4`, one test per vector: its adapter builds each actor and
command map from fixed tables, a fresh id per step (a probe's own), reads the
map and the struct back, judges `{:ok, _, :accepted}` admitted and folds the
returned struct, and names every other outcome by a fixed table: `duplicate` for
`{:ok, gate, :duplicate}` with the struct unchanged, else the error atom. It has
no frame types.

## Self-test

```sh
export PATH=/opt/bizkit-lean/bin:$PATH   # the pinned Lean
bash formal/vectors/check.sh --self-test
```

`toy.vec` holds four hand-written vectors of `BizKitVectorsSelfTest.toySpec`, a
one-holder-per-key fence over two instances. The self-test requires the
unchanged toy, and its vectors repeated over three `vector_lines%` chunks, to
pass. It requires the kernel to refute each copy that corrupts one kind of
record: a `step`, `pre` or control-mode verdict, a fenced flag, an event that
does not decode, an unknown mode, an annotation before the first step, an added
or removed line, a probe (also a second one on a step, and one in the third
chunk of the repeated copy), either `inv` token, the final state, the header,
the instance, a stray or truncated record, a record kind other than `step` and
`pre`, an `end` or `vector` line with an extra token, an empty body. The kernel
must refute a spec whose classes share a code, and the tokenizer must reject a
double space, a tab, an empty line, carriage returns and a missing final
newline. `BizKitVectorsSelfTest.flatten_chunks` proves that the chunks flatten
back to the file's lines, and `toy_parts` that `vector_parts% "toy.vec" 3` is
the toy's lines in three parts (the header, three vectors, one), which
`toy_parts_hold` proves through `check_parts` and `checkAll_of_parts`.

The same module's `ToySpec` is a two-state lamp whose state lines come from a
field table (`BizKitVectors.Codec.Table`). Its `#guard`s pin the file its link
generates through walks, control walks, prefixed walks, twins and a `cover`
part, require that file to pass `checkAll`, require a `cover` part to fail when
it reaches more or fewer presence classes than it names, require the generator
to fail with `VectorSpec.write`'s error on each kind of history it refuses, and
require the table
to read back each state from the lines itf.py writes of it and to refuse a token
outside its var's kind or atoms.
