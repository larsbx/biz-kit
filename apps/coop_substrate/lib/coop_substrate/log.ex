defmodule CoopSubstrate.Log do
  @moduledoc """
  The append-only canonical log (phase1a_plan step 6; SUBSTRATE.md §4).

  Layout inside the event store:

    * Every event is appended — atomically, batches included — to the single
      physical stream `"ledger"`. Its order IS the global chain:
      `global_seq` == ledger stream version, assigned here, embedded in the
      hashed record.
    * Each event is additionally *linked* into its derived per-stream stream
      (`Envelope.stream_id/1`) for cheap selective reads. Links are a derived
      index, never canonical truth: per-stream integrity lives in the
      `prev_stream_hash`/`stream_seq` fields inside the hashed record, and
      missing links are repaired from the ledger on restart.

  Verify-on-append (all before anything persists; a batch is all-or-nothing):
  structural validity (type registered, payload schema, `chapter_id`,
  signer-set shape), signature-set completeness, every Ed25519 signature
  valid over the re-encoded core, canonical encodability with size/depth
  caps, and no prior log assignment. The single serialized appender
  (hand-off §1: ONE canonical log) assigns both chains.

  The appender is one process for the whole cluster
  (`BizKit.Cluster.Singleton`; docs/architecture/2026-10-19-cluster.md).
  Should two ever run, say on either side of a partition, the store's
  expected-version check admits only one's append; the other stops on the
  refusal and starts again from the store, so the chain never forks.

  What is signed is what is stored is what is replayed: the store holds the
  `CoopEventCanonicalV1` bytes of the full record verbatim (bytea,
  pass-through serializer); reads re-decode strictly and re-verify.
  """

  use GenServer

  alias CoopSubstrate.Canonical
  alias CoopSubstrate.Crypto
  alias CoopSubstrate.Domains
  alias CoopSubstrate.Projections.AdmissionGate, as: Gate
  alias CoopSubstrate.Protocol.Envelope
  alias CoopSubstrate.Protocol.StreamRoot
  alias CoopSubstrate.Protocol.TypeRegistry
  alias CoopSubstrate.ULID

  @ledger "ledger"
  @server BizKit.Cluster.Singleton.name(__MODULE__)
  @page 1_000
  # The domains whose event types the appender registers at boot, in order.
  @domains [CoopSubstrate.Procurement, CoopSubstrate.Scf]

  defmodule Head do
    @moduledoc false
    defstruct global_seq: 0, global_hash: nil, streams: %{}
  end

  # -- lifecycle ---------------------------------------------------------------

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(_opts) do
    :ok = register_types!()
    {head, gate, links} = recover()
    :ok = repair_links(links)
    {:ok, %{head: head, gate: gate}}
  end

  @doc "How any node calls the appender."
  @spec server() :: GenServer.server()
  def server, do: @server

  @doc """
  Registers the event types of every domain the appender admits beyond the
  type registry's own: Procurement's then SCF's
  (`TypeRegistry.register_extra!/2`), then those of the configured domains
  (`CoopSubstrate.Domains`); `init/1` calls it before replay. The
  formal TY condition reviews exactly these and the registry's own
  (formal/README.md).
  """
  @spec register_types!() :: :ok
  def register_types! do
    Enum.each(@domains, &(:ok = &1.register_types!()))
    Domains.register!()
  end

  @doc "The event types Procurement and SCF register, by name."
  @spec event_types() :: %{String.t() => map()}
  def event_types, do: Enum.reduce(@domains, %{}, &Map.merge(&2, &1.event_types()))

  # -- write API ---------------------------------------------------------------

  @doc """
  Append one envelope or an atomic batch. Every envelope is fully verified
  first; if any fails, nothing persists. Returns the envelopes with their
  log-assigned fields.
  """
  @spec append(Envelope.t() | [Envelope.t()], GenServer.server()) ::
          {:ok, [Envelope.t()]} | {:error, term()}
  def append(envelope_or_envelopes, server \\ @server)

  def append(%Envelope{} = envelope, server), do: append([envelope], server)

  def append(envelopes, server) when is_list(envelopes) do
    GenServer.call(server, {:append, envelopes})
  end

  @doc """
  `append/2`, admitted only if `guard` holds of the gate at admission:
  `{module, function, args}`, called as `apply(module, function, [gate | args])`
  in the appender itself, so nothing can be appended between the check and
  the batch. It returns `:ok` or `{:error, reason}`.
  """
  @spec append_if([Envelope.t()], {module(), atom(), list()}, GenServer.server()) ::
          {:ok, [Envelope.t()]} | {:error, term()}
  def append_if(envelopes, {_m, _f, _a} = guard, server \\ @server) when is_list(envelopes),
    do: GenServer.call(server, {:append, envelopes, guard})

  @doc "Current global head: `%{global_seq: n, global_hash: <<_::256>> | nil}`."
  @spec head(GenServer.server()) :: %{global_seq: non_neg_integer(), global_hash: binary() | nil}
  def head(server \\ @server) do
    GenServer.call(server, :head)
  end

  @doc """
  The validity-gate state at the head: the combined fold the appender admits
  against. A copy, for read-side decisions that must agree with admission.
  """
  @spec gate(GenServer.server()) :: map()
  def gate(server \\ @server), do: GenServer.call(server, :gate)

  @doc "The current gate and its exact revision, obtained in a single appender call."
  @spec read_snapshot(GenServer.server()) :: {map(), {non_neg_integer(), binary() | nil}}
  def read_snapshot(server \\ @server), do: GenServer.call(server, :read_snapshot)

  @doc """
  Trusted host subscription effect under current signed authority. The SQL
  connection must target this ledger's database/schema. The effect must be a
  bounded synchronous journal operation or HTTPS POST, and MUST NOT call Log.
  The ledger stream row stays locked until the effect returns. No canonical
  event is appended here; the discovery journal remains operational state.
  """
  def federation_effect(context, request, effect) when is_function(effect, 0),
    do:
      GenServer.call(
        Map.get(context, :server, @server),
        {:federation_effect, context, request, effect},
        :infinity
      )

  @doc """
  Commit one staging agent launch admission under current signed authority.

  `context` must be exactly `%{environment: :staging}`. The canonical store's
  running connection pool and cached schema are used internally; caller connection,
  transaction and callback overrides are refused. `request` contains the run
  key, grant locators, trusted registry/requirements snapshot, exact expected
  plan and committed lease. The host must obtain consent independently.

  The actual ledger row is locked before the operational attempt. The receipt
  is returned after commit and records which signed head admitted the request.
  It does not launch a backend, append a business event, prove termination, or
  make mutable host policy and later external execution atomic with revocation.
  """
  def admit_agent_launch(context, request, server \\ @server) do
    GenServer.call(server, {:admit_agent_launch, context, request}, 10_000)
  catch
    :exit, _ -> {:error, :agent_launch_admission_unavailable}
  end

  @doc "Current-authority private procurement snapshot, checked in the appender."
  def procurement_snapshot(%Envelope{} = request, server \\ @server),
    do: GenServer.call(server, {:procurement_snapshot, request})

  @doc "An SCF book under the current accountant grant, checked in the appender."
  def scf_book(%Envelope{} = request, server \\ @server),
    do: GenServer.call(server, {:scf_book, request})

  @doc "Read-only procurement contract review under the current operator grant."
  def procurement_contract_review(%Envelope{} = request, server \\ @server),
    do: GenServer.call(server, {:procurement_contract_review, request})

  # -- read API (straight from the store; no serialization needed) -------------

  @doc """
  All events in global order. `as_of: n` reads only events with
  `global_seq <= n` (06 P1 as-of evaluation); `from: n` only those with
  `global_seq >= n`.
  """
  @spec read_all(keyword()) :: {:ok, [Envelope.t()]} | {:error, term()}
  def read_all(opts \\ []) do
    limit = Keyword.get(opts, :as_of, :infinity)
    from = Keyword.get(opts, :from, 1)

    with {:ok, records} <-
           fold_ledger([], fn env, _bytes, acc -> [env | acc] end, limit, from) do
      {:ok, Enum.reverse(records)}
    end
  end

  @doc "One stream in stream order, via its link stream. Supports `as_of:`."
  @spec read_stream(String.t(), keyword()) :: {:ok, [Envelope.t()]} | {:error, term()}
  def read_stream(stream_id, opts \\ []) when is_binary(stream_id) do
    as_of = Keyword.get(opts, :as_of, :infinity)

    with {:ok, recorded} <- read_recorded(stream_id) do
      recorded
      |> Enum.reduce_while({:ok, []}, fn event, {:ok, acc} ->
        case decode_record(event.data) do
          {:ok, env} when as_of == :infinity or env.global_seq <= as_of ->
            {:cont, {:ok, [env | acc]}}

          {:ok, _past_as_of} ->
            {:cont, {:ok, acc}}

          {:error, reason} ->
            {:halt, {:error, {:corrupt_record, event.event_id, reason}}}
        end
      end)
      |> case do
        {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
        error -> error
      end
    end
  end

  @doc """
  Full audit of both hash-chains, from the raw stored bytes: strict canonical
  decode, every signature re-verified, `event_hash` recomputed, and both the
  global and per-stream prev-hash/sequence links checked for every event.
  Detects any mutation, deletion, or out-of-chain insert.
  """
  @spec verify_chains(keyword()) :: :ok | {:error, [term()]}
  def verify_chains(opts \\ []) do
    limit = Keyword.get(opts, :as_of, :infinity)
    initial = {%Head{}, []}

    result =
      fold_ledger_raw(initial, limit, fn position, bytes, {head, breaks} ->
        case audit_record(position, bytes, head) do
          {:ok, head, _env} -> {head, breaks}
          {:error, break, head} -> {head, [break | breaks]}
        end
      end)

    with {:ok, {_head, breaks}} <- result do
      case breaks do
        [] -> :ok
        breaks -> {:error, Enum.reverse(breaks)}
      end
    end
  end

  # -- checkpoints (Phase 1D; hand-off §6 item 16) ------------------------------

  @doc """
  A self-contained, externalizable checkpoint: the canonical encoding of the
  current global head, signed by a `checkpoint`-role key
  (docs/phase1d_plan.md P6). Publishing the blob outside the primary
  database commits the operator to the entire history — altering append-only
  history is protected-objectives class (00 Art. VI), and this is its
  detection mechanism. Emission does not consult the registry; verification
  does.
  """
  @spec checkpoint(String.t(), String.t(), <<_::256>>) :: {:ok, binary()} | {:error, term()}
  def checkpoint(chapter_id, key_id, seed) do
    case head() do
      %{global_seq: 0} ->
        {:error, :empty_log}

      %{global_seq: seq, global_hash: hash} ->
        # 12A: V2 adds the stream-heads root, so an exported bundle can
        # prove completeness offline (docs/phase12a_plan.md). V1 blobs
        # verify forever (the §1.3 spirit applied to the blob format).
        {:ok, heads} = stream_heads(chapter_id, as_of: seq)

        {:ok, body} =
          Canonical.encode(%{
            "schema" => "CheckpointV2",
            "chapter_id" => chapter_id,
            "key_id" => key_id,
            "global_seq" => seq,
            "global_hash" => {:bytes, hash},
            "stream_heads_root" => {:bytes, StreamRoot.root(heads)}
          })

        Canonical.encode(%{
          "body" => {:bytes, body},
          "signature" => {:bytes, Crypto.sign(body, seed)}
        })
    end
  end

  @doc """
  The chapter's per-stream last-event hashes as of `as_of:` (default: the
  whole log) — the leaves the checkpoint's stream-heads root commits to
  (12A). A pure fold over the ledger.
  """
  @spec stream_heads(String.t(), keyword()) :: {:ok, %{String.t() => binary()}} | {:error, term()}
  def stream_heads(chapter_id, opts \\ []) do
    limit = Keyword.get(opts, :as_of, :infinity)
    prefix = chapter_id <> "/"

    fold_ledger(
      %{},
      fn env, _bytes, heads ->
        if String.starts_with?(env.stream_id, prefix) do
          {:ok, hash} = Envelope.event_hash(env)
          Map.put(heads, env.stream_id, hash)
        else
          heads
        end
      end,
      limit
    )
  end

  @doc """
  Independent checkpoint verification: audits both hash chains up to the
  claimed position, recomputes the head from the raw stored bytes, and
  validates the signature against the chapter's `checkpoint` keys **as of
  that position** — later revocation never invalidates a historical
  attestation, and a revoked key cannot attest any later head.
  """
  @spec verify_checkpoint(binary()) :: :ok | {:error, term()}
  def verify_checkpoint(blob) when is_binary(blob) do
    with {:ok, {body, signature}} <- unpack_checkpoint(blob),
         {:ok, cp} <- unpack_checkpoint_body(body),
         :ok <- verify_chains(as_of: cp.global_seq),
         {:ok, recomputed} <- head_at(cp.global_seq),
         {:ok, gate} <- replay(Gate, as_of: cp.global_seq) do
      declared = Map.get(gate.role_keys[{cp.chapter_id, "checkpoint"}] || %{}, cp.key_id)

      cond do
        recomputed != cp.global_hash ->
          {:error, :head_mismatch}

        declared == nil ->
          {:error, {:checkpoint_key_not_declared, cp.chapter_id, cp.key_id}}

        not Crypto.verify(body, signature, declared) ->
          {:error, :bad_signature}

        cp.stream_heads_root != nil ->
          # V2 (12A): the stream-heads root must recompute from the ledger
          # as of the attested position.
          case stream_heads(cp.chapter_id, as_of: cp.global_seq) do
            {:ok, heads} ->
              if StreamRoot.root(heads) == cp.stream_heads_root do
                :ok
              else
                {:error, :stream_root_mismatch}
              end

            {:error, _} = error ->
              error
          end

        true ->
          :ok
      end
    end
  end

  @doc """
  The stored global head, read from the ledger itself rather than from the
  appender. A reader beside a running appender, or with none, pins a bounded
  canonical prefix this way without starting Log (whose recovery repairs
  linked streams). `replay_verified/2` checks the signatures, both chains,
  and this exact head against the same raw records it folds.
  """
  @spec stored_head() ::
          {:ok, %{global_seq: non_neg_integer(), global_hash: binary() | nil}}
          | {:error, term()}
  def stored_head do
    case CoopSubstrate.EventStore.stream_info("ledger") do
      {:ok, %{stream_version: sequence}} when is_integer(sequence) and sequence > 0 ->
        with {:ok, hash} <- head_at(sequence),
             do: {:ok, %{global_seq: sequence, global_hash: hash}}

      {:ok, %{stream_version: 0}} ->
        {:ok, %{global_seq: 0, global_hash: nil}}

      {:error, :stream_not_found} ->
        {:ok, %{global_seq: 0, global_hash: nil}}

      {:error, reason} ->
        {:error, {:ledger_read_failed, reason}}

      _ ->
        {:error, :invalid_ledger_head}
    end
  end

  @doc "The recomputed global head hash at `global_seq`, from raw ledger bytes."
  @spec head_at(pos_integer()) :: {:ok, binary()} | {:error, term()}
  def head_at(global_seq) when is_integer(global_seq) and global_seq > 0 do
    with {:ok, {seq, hash}} <-
           fold_ledger_raw({0, nil}, global_seq, fn position, bytes, _acc ->
             {position, :crypto.hash(:sha256, bytes)}
           end) do
      if seq == global_seq, do: {:ok, hash}, else: {:error, {:unknown_global_seq, global_seq}}
    end
  end

  defp unpack_checkpoint(blob) do
    case Canonical.decode(blob) do
      {:ok, %{"body" => {:bytes, body}, "signature" => {:bytes, sig}}} -> {:ok, {body, sig}}
      {:ok, _other} -> {:error, :malformed_checkpoint}
      {:error, _} = error -> error
    end
  end

  defp unpack_checkpoint_body(body) do
    case Canonical.decode(body) do
      {:ok,
       %{
         "schema" => "CheckpointV1",
         "chapter_id" => chapter_id,
         "key_id" => key_id,
         "global_seq" => seq,
         "global_hash" => {:bytes, hash}
       }}
      when is_integer(seq) and seq > 0 ->
        {:ok,
         %{
           chapter_id: chapter_id,
           key_id: key_id,
           global_seq: seq,
           global_hash: hash,
           stream_heads_root: nil
         }}

      {:ok,
       %{
         "schema" => "CheckpointV2",
         "chapter_id" => chapter_id,
         "key_id" => key_id,
         "global_seq" => seq,
         "global_hash" => {:bytes, hash},
         "stream_heads_root" => {:bytes, root}
       }}
      when is_integer(seq) and seq > 0 ->
        {:ok,
         %{
           chapter_id: chapter_id,
           key_id: key_id,
           global_seq: seq,
           global_hash: hash,
           stream_heads_root: root
         }}

      {:ok, _other} ->
        {:error, :malformed_checkpoint}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Deterministic replay (phase1a_plan step 7): a pure fold of `projection`
  (a `CoopSubstrate.Projection`) over the log in `global_seq` order — never
  timestamp order. Supports `as_of:` like the other reads. Replaying the
  same log twice reproduces the same state exactly.
  """
  @spec replay(module(), keyword()) :: {:ok, term()} | {:error, term()}
  def replay(projection, opts \\ []) when is_atom(projection) do
    limit = Keyword.get(opts, :as_of, :infinity)

    fold_ledger(
      projection.init(),
      fn env, _bytes, state ->
        projection.handle_event(env, state)
      end,
      limit
    )
  end

  @doc """
  Replay a pure projection from genesis to the supplied head. Verify the
  signatures and both chains on the same raw records being replayed. A short
  read, a different head, or an invalid record yields no projection result.
  """
  @spec replay_verified(module(), %{global_seq: non_neg_integer(), global_hash: binary() | nil}) ::
          {:ok, term()} | {:error, term()}
  def replay_verified(projection, %{global_seq: sequence, global_hash: hash})
      when is_atom(projection) and
             ((sequence == 0 and is_nil(hash)) or
                (is_integer(sequence) and sequence > 0 and is_binary(hash) and
                   byte_size(hash) == 32)) do
    initial = {:ok, %Head{}, projection.init()}

    with {:ok, result} <-
           fold_ledger_raw(initial, sequence, fn
             position, bytes, {:ok, head, state} ->
               case audit_record(position, bytes, head) do
                 {:ok, head, env} -> {:ok, head, projection.handle_event(env, state)}
                 {:error, break, _head} -> {:error, {:unverified_ledger_prefix, break}}
               end

             _, _, error ->
               error
           end) do
      case result do
        {:ok, %Head{global_seq: ^sequence, global_hash: ^hash}, state} -> {:ok, state}
        {:ok, _head, _state} -> {:error, :ledger_head_mismatch}
        {:error, _} = error -> error
      end
    end
  end

  def replay_verified(_, _), do: {:error, :invalid_ledger_head}

  @doc """
  Signed per-stream export (08 §1, minimal for 1A): the stream's raw
  canonical records, independently verifiable via `verify_export/1` with no
  access to this store.
  """
  @spec export_stream(String.t()) :: {:ok, [binary()]} | {:error, term()}
  def export_stream(stream_id) when is_binary(stream_id) do
    with {:ok, recorded} <- read_recorded(stream_id) do
      {:ok, Enum.map(recorded, & &1.data)}
    end
  end

  @doc """
  Independent verification of an exported stream: strict decode, signatures,
  and the per-stream chain (`stream_seq` contiguous from 1,
  `prev_stream_hash` linking each record to the previous one's hash).
  """
  @spec verify_export([binary()]) :: {:ok, [Envelope.t()]} | {:error, term()}
  def verify_export(records) when is_list(records) do
    records
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, [], nil}, fn {bytes, seq}, {:ok, acc, prev} ->
      with {:ok, env} <- decode_record(bytes),
           :ok <- Envelope.verify(env),
           true <- env.stream_seq == seq or {:error, {:stream_seq_gap, seq, env.stream_seq}},
           true <-
             env.prev_stream_hash == prev_hash(prev) or {:error, {:stream_chain_break, seq}} do
        {:cont, {:ok, [env | acc], env}}
      else
        {:error, reason} -> {:halt, {:error, {:export_invalid, seq, reason}}}
      end
    end)
    |> case do
      {:ok, reversed, _prev} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  # -- GenServer ---------------------------------------------------------------

  @impl true
  def handle_call(:head, _from, %{head: head} = state) do
    {:reply, %{global_seq: head.global_seq, global_hash: head.global_hash}, state}
  end

  def handle_call(:gate, _from, %{gate: gate} = state), do: {:reply, gate, state}

  def handle_call(:read_snapshot, _from, %{head: head, gate: gate} = state),
    do: {:reply, {gate, {head.global_seq, head.global_hash}}, state}

  def handle_call({:procurement_snapshot, request}, _from, state) do
    {:reply, CoopSubstrate.Procurement.read_snapshot(request, state.gate), state}
  end

  def handle_call({:scf_book, request}, _from, state) do
    {:reply, CoopSubstrate.Scf.read_book(request, state.gate), state}
  end

  def handle_call({:procurement_contract_review, request}, _from, state) do
    {:reply, CoopSubstrate.Procurement.read_contract_review(request, state.gate), state}
  end

  def handle_call({:federation_effect, context, request, effect}, _from, state) do
    result = CoopSubstrate.FederationFence.run(context, state.head, state.gate, request, effect)
    {:reply, result, state}
  end

  def handle_call({:admit_agent_launch, context, request}, _from, state) do
    result = CoopSubstrate.AgentLaunchAdmission.run(context, state.head, state.gate, request)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:append, envelopes}, from, state),
    do: handle_call({:append, envelopes, nil}, from, state)

  def handle_call({:append, envelopes, guard}, _from, %{head: head, gate: gate} = state) do
    with :ok <- verify_batch(envelopes),
         :ok <- guard(guard, gate) do
      case duplicate(envelopes, gate) do
        {:ok, accepted} -> {:reply, {:ok, accepted}, state}
        {:error, reason} -> {:reply, {:error, reason}, state}
        :new -> append_verified(envelopes, head, gate, state)
      end
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  defp duplicate(envelopes, gate) do
    case CoopSubstrate.CommercialAdmission.duplicate(envelopes, gate) do
      :new -> procurement_duplicate(envelopes, gate)
      result -> result
    end
  end

  defp procurement_duplicate(envelopes, gate) do
    case CoopSubstrate.Procurement.duplicate(envelopes, gate) do
      :new -> commercial_duplicate(envelopes, gate)
      result -> result
    end
  end

  defp commercial_duplicate(envelopes, gate) do
    case CoopSubstrate.CommercialSetoffAdmission.duplicate(envelopes, gate) do
      :new -> scf_duplicate(envelopes, gate)
      result -> result
    end
  end

  defp scf_duplicate(envelopes, gate) do
    case CoopSubstrate.Scf.duplicate(envelopes, gate) do
      :new -> existing_duplicate(envelopes, gate)
      result -> result
    end
  end

  defp existing_duplicate(envelopes, gate) do
    case CoopSubstrate.GroupBuys.duplicate(envelopes, gate.group_buys) do
      :new -> CoopSubstrate.Tasks.duplicate(envelopes, gate.orchestration)
      result -> result
    end
  end

  defp append_verified(envelopes, head, gate, state) do
    # Tentative assignment is pure. Full source-record hashes must be identical
    # during ordered batch validation and committed/recovery folds. No state is
    # published until validation, encoding and expected-version persistence pass.
    with {:ok, assigned, new_head} <- assign_chains(envelopes, head),
         :ok <- verify_validity(assigned, gate),
         {:ok, event_data} <- encode_batch(assigned),
         :ok <- persist(event_data, head.global_seq) do
      link_batch(assigned, head)
      :ok = CoopSubstrate.Feed.publish(assigned)
      new_gate = Enum.reduce(assigned, gate, &Gate.handle_event/2)
      {:reply, {:ok, assigned}, %{state | head: new_head, gate: new_gate}}
    else
      # Another appender moved the ledger: this one's head is stale. Stop, and
      # start again from the store.
      {:error, {:store_append_failed, :wrong_expected_version}} = error ->
        {:stop, :ledger_moved, error, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  # -- append internals ---------------------------------------------------------

  defp guard(nil, _gate), do: :ok
  defp guard({m, f, a}, gate), do: apply(m, f, [gate | a])

  defp verify_batch([]), do: {:error, :empty_batch}

  defp verify_batch(envelopes) do
    envelopes
    |> Enum.with_index()
    |> Enum.find_value(fn {env, index} ->
      cond do
        not match?(%Envelope{}, env) ->
          {:error, {:not_an_envelope, index}}

        Envelope.appended?(env) ->
          {:error, {:already_appended, index, env.event_id}}

        true ->
          case Envelope.verify(env) do
            :ok -> nil
            {:error, reason} -> {:error, {:reject, index, reason}}
          end
      end
    end)
    |> case do
      nil -> check_batch_event_ids(envelopes)
      error -> error
    end
  end

  defp check_batch_event_ids(envelopes) do
    ids = Enum.map(envelopes, & &1.event_id)

    if length(Enum.uniq(ids)) == length(ids) do
      :ok
    else
      {:error, :duplicate_event_id_in_batch}
    end
  end

  # Log-dependent validity (Phase 1B; 09 gated-N): each envelope is checked
  # against the gate state — the pure Membership fold of the log so far —
  # advanced through the batch in order so event N sees N-1. Rejection aborts
  # the whole batch before persistence; the advanced gate is recomputed from
  # the assigned envelopes only after the append succeeds. Assignment is now
  # tentative and precedes this check: commercial provenance reads full-record
  # hashes, so pre-commit and replay folds must see identical chain fields.
  # Defer cross-task constraints (e.g. never disable the last owner) to the
  # batch's final state so a governed rotation (disable + enable) is atomic.
  defp verify_validity(envelopes, gate) do
    envelopes
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, Map.put(gate, :defer_transition, true)}, fn {env, index},
                                                                           {:ok, gate} ->
      result =
        with :ok <- CoopSubstrate.Procurement.live_check(env, gate),
             :ok <- CoopSubstrate.Scf.live_check(env, gate),
             :ok <- CoopSubstrate.GroupBuys.live_check(env, gate),
             :ok <- CoopSubstrate.RestaurantStock.live_check(env, gate),
             do: TypeRegistry.validity_check(env, gate)

      case result do
        :ok -> {:cont, {:ok, Gate.handle_event(env, gate)}}
        {:error, reason} -> {:halt, {:error, {:reject, index, reason}}}
      end
    end)
    |> case do
      {:ok, final} -> batch_owners(gate, final, length(envelopes) - 1)
      error -> error
    end
  end

  defp batch_owners(before, final, last) do
    case TaskCore.Admission.check_transition(before.orchestration, final.orchestration) do
      :ok -> :ok
      {:error, reason} -> {:error, {:reject, last, reason}}
    end
  end

  defp assign_chains(envelopes, %Head{} = head) do
    envelopes
    |> Enum.reduce_while({:ok, [], head}, fn env, {:ok, acc, head} ->
      {:ok, stream_id} = Envelope.stream_id(env)
      {stream_seq, stream_hash} = Map.get(head.streams, stream_id, {0, nil})

      assigned =
        Envelope.with_log_assignment(env, %{
          stream_id: stream_id,
          stream_seq: stream_seq + 1,
          global_seq: head.global_seq + 1,
          prev_stream_hash: stream_hash,
          prev_global_hash: head.global_hash
        })

      case Envelope.event_hash(assigned) do
        {:ok, hash} ->
          head = %Head{
            global_seq: head.global_seq + 1,
            global_hash: hash,
            streams: Map.put(head.streams, stream_id, {stream_seq + 1, hash})
          }

          {:cont, {:ok, [assigned | acc], head}}

        {:error, reason} ->
          {:halt, {:error, {:reject, env.event_id, reason}}}
      end
    end)
    |> case do
      {:ok, reversed, head} -> {:ok, Enum.reverse(reversed), head}
      error -> error
    end
  end

  defp encode_batch(envelopes) do
    envelopes
    |> Enum.reduce_while({:ok, []}, fn env, {:ok, acc} ->
      with {:ok, uuid} <- ULID.to_uuid(env.event_id),
           {:ok, bytes} <- Canonical.encode(Envelope.full_record_term(env)) do
        event = %EventStore.EventData{
          event_id: uuid,
          event_type: env.type,
          data: bytes,
          metadata: nil
        }

        {:cont, {:ok, [event | acc]}}
      else
        {:error, reason} -> {:halt, {:error, {:reject, env.event_id, reason}}}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  defp persist(event_data, expected_version) do
    case CoopSubstrate.EventStore.append_to_stream(@ledger, expected_version, event_data) do
      :ok -> :ok
      {:error, reason} -> {:error, {:store_append_failed, reason}}
    end
  end

  # Links are best-effort here and repaired on restart; canonical truth is
  # already durable in the ledger by the time we link.
  defp link_batch(assigned, %Head{}) do
    assigned
    |> Enum.chunk_by(& &1.stream_id)
    |> Enum.each(fn [%{stream_id: stream_id, stream_seq: first_seq} | _] = group ->
      link(stream_id, first_seq - 1, group)
    end)
  end

  defp link(stream_id, expected_version, envelopes) do
    event_ids =
      Enum.map(envelopes, fn env ->
        {:ok, uuid} = ULID.to_uuid(env.event_id)
        uuid
      end)

    case CoopSubstrate.EventStore.link_to_stream(stream_id, expected_version, event_ids) do
      :ok ->
        :ok

      {:error, reason} ->
        require Logger
        Logger.warning("stream link failed (repaired on restart): #{inspect(reason)}")
        :ok
    end
  end

  # -- recovery ----------------------------------------------------------------

  # Rebuild heads AND the validity-gate state from the ledger in one pass,
  # and collect per-stream event uuids so missing links (crash between append
  # and link) can be repaired.
  defp recover do
    # Admission projections must not rebuild from a reordered or broken chain.
    :ok = audit_history!()
    initial = {%Head{}, Gate.init(), %{}}

    {:ok, {head, gate, links}} =
      fold_ledger(initial, fn env, bytes, {head, gate, links} ->
        hash = :crypto.hash(:sha256, bytes)
        {:ok, uuid} = ULID.to_uuid(env.event_id)

        head = %Head{
          global_seq: env.global_seq,
          global_hash: hash,
          streams: Map.put(head.streams, env.stream_id, {env.stream_seq, hash})
        }

        {head, Gate.handle_event(env, gate),
         Map.update(links, env.stream_id, [uuid], &[uuid | &1])}
      end)

    {head, gate,
     Map.new(links, fn {stream_id, reversed} -> {stream_id, Enum.reverse(reversed)} end)}
  end

  # An event of a domain this release lacks breaks nothing, but nothing can check
  # or replay it either: name its type rather than report a broken chain.
  defp audit_history! do
    with {:error, breaks} = error <- verify_chains() do
      if Enum.all?(breaks, &undeclared?/1), do: raise(ArgumentError, undeclared()), else: error
    end
  end

  defp undeclared?({:break, _position, reasons}),
    do: Enum.all?(reasons, &match?({_check, :unknown_type}, &1))

  defp undeclared?(_reason), do: false

  defp undeclared do
    {:ok, types} =
      fold_ledger(MapSet.new(), fn env, _bytes, types -> MapSet.put(types, env.type) end)

    names = types |> Enum.reject(&TypeRegistry.registered?/1) |> Enum.sort() |> Enum.join(", ")

    "the ledger holds events whose domain this release does not configure " <>
      "(config :coop_substrate, :domains): " <> names
  end

  defp repair_links(links) do
    Enum.each(links, fn {stream_id, uuids} ->
      linked = current_link_version(stream_id)
      expected = length(uuids)

      if linked < expected do
        missing = Enum.drop(uuids, linked)
        :ok = CoopSubstrate.EventStore.link_to_stream(stream_id, linked, missing)
      end
    end)
  end

  defp current_link_version(stream_id) do
    case CoopSubstrate.EventStore.stream_info(stream_id) do
      {:ok, %{stream_version: version}} -> version
      {:error, :stream_not_found} -> 0
    end
  end

  # -- shared read internals -----------------------------------------------------

  defp fold_ledger(acc, fun, limit \\ :infinity, from \\ 1) do
    page_ledger(from, acc, limit, fn position, bytes, acc ->
      case decode_record(bytes) do
        {:ok, env} ->
          fun.(env, bytes, acc)

        {:error, reason} ->
          raise "corrupt ledger record at global_seq #{position}: #{inspect(reason)}"
      end
    end)
  end

  defp fold_ledger_raw(acc, limit, fun), do: page_ledger(1, acc, limit, fun)

  defp page_ledger(start, acc, limit, fun) do
    count = if limit == :infinity, do: @page, else: min(@page, limit - start + 1)

    if count <= 0 do
      {:ok, acc}
    else
      case CoopSubstrate.EventStore.read_stream_forward(@ledger, start, count) do
        {:ok, events} ->
          acc =
            events
            |> Enum.with_index(start)
            |> Enum.reduce(acc, fn {event, position}, acc -> fun.(position, event.data, acc) end)

          if length(events) < count do
            {:ok, acc}
          else
            page_ledger(start + count, acc, limit, fun)
          end

        {:error, :stream_not_found} ->
          {:ok, acc}

        {:error, reason} ->
          {:error, {:store_read_failed, reason}}
      end
    end
  end

  defp decode_record(bytes) do
    with {:ok, term} <- Canonical.decode(bytes) do
      Envelope.from_full_record_term(term)
    end
  end

  defp prev_hash(nil), do: nil

  defp prev_hash(%Envelope{} = env) do
    {:ok, hash} = Envelope.event_hash(env)
    hash
  end

  # -- chain audit ---------------------------------------------------------------

  # Collect EVERY failed check for a record — the acceptance criterion is
  # that both chains independently detect tampering, so the audit must not
  # stop at the first break it finds. The head still advances past a broken
  # record (onto its stored hash) so later breaks are reported too.
  defp audit_record(position, bytes, %Head{} = head) do
    case decode_record(bytes) do
      {:ok, env} ->
        signature_breaks =
          case Envelope.verify(env) do
            :ok -> []
            {:error, reason} -> [{:signature, reason}]
          end

        breaks = signature_breaks ++ check_chains(position, env, head)

        # event_hash is DEFINED as SHA-256 over the stored canonical bytes,
        # so hash the bytes directly: identical for intact records, and total
        # even for tampered ones (which must be reported, never crash).
        hash = :crypto.hash(:sha256, bytes)

        new_head = %Head{
          global_seq: position,
          global_hash: hash,
          streams: Map.put(head.streams, env.stream_id, {env.stream_seq, hash})
        }

        case breaks do
          [] -> {:ok, new_head, env}
          breaks -> {:error, {:break, position, breaks}, new_head}
        end

      {:error, reason} ->
        new_head = %Head{head | global_seq: position, global_hash: :crypto.hash(:sha256, bytes)}
        {:error, {:break, position, [{:decode, reason}]}, new_head}
    end
  end

  defp check_chains(position, env, %Head{} = head) do
    {stream_seq, stream_hash} = Map.get(head.streams, env.stream_id, {0, nil})

    stream_id_breaks =
      case Envelope.stream_id(env) do
        {:ok, derived} when derived == env.stream_id -> []
        {:ok, derived} -> [{:stream_id_mismatch, env.stream_id, derived}]
        {:error, reason} -> [{:stream_id_underivable, reason}]
      end

    [
      {env.global_seq != position, {:global_seq_mismatch, env.global_seq}},
      {env.prev_global_hash != head.global_hash, :global_chain_break},
      {env.stream_seq != stream_seq + 1, {:stream_seq_mismatch, env.stream_seq}},
      {env.prev_stream_hash != stream_hash, :stream_chain_break}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> Kernel.++(stream_id_breaks)
  end

  defp read_recorded(stream_id) do
    case CoopSubstrate.EventStore.read_stream_forward(stream_id, 0, @page) do
      {:ok, events} when length(events) < @page ->
        {:ok, events}

      {:ok, first_page} ->
        read_recorded_pages(stream_id, length(first_page) + 1, first_page)

      {:error, :stream_not_found} ->
        {:ok, []}

      {:error, reason} ->
        {:error, {:store_read_failed, reason}}
    end
  end

  defp read_recorded_pages(stream_id, start, acc) do
    case CoopSubstrate.EventStore.read_stream_forward(stream_id, start, @page) do
      {:ok, events} when length(events) < @page -> {:ok, acc ++ events}
      {:ok, events} -> read_recorded_pages(stream_id, start + @page, acc ++ events)
      {:error, reason} -> {:error, {:store_read_failed, reason}}
    end
  end
end
