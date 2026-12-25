defmodule CoopSubstrate.Domains do
  @moduledoc """
  The domain port: business domains join the ledger by configuration, and the
  core names none (docs/architecture/2026-12-22-domain-port.md, rules P1-P12).

      config :coop_substrate, :domains, ovens: OvenDomain

  The key is the domain's slot in the gate (`gate.ovens`). A domain is a pure
  module implementing the callbacks below, which names nothing of the core; it
  sees `t:view/0`, never the gate. `register!/0` validates the list at boot and
  publishes it; every other function reads what was published.

  One domain may switch others on and off (rule P11):

      config :coop_substrate, :domain_switch, by: :extensions, slots: [:ovens]

  An event of a switched domain is admitted only while the domain `by` says that the
  release which is running is enabled, or if it only winds down work already admitted.

  This is an interface, not a sandbox: a domain runs inside the appender with
  everything the VM can do, so its owner reviews and compiles it in.
  """

  alias CoopSubstrate.Projections.AdmissionGate
  alias CoopSubstrate.Protocol.{Envelope, TypeRegistry}

  require Logger

  @typedoc """
  `%{slot => state, role_keys: the declared role keys of the event's chapter}`, and the
  state of each slot the domain `reads/0`.
  """
  @type view :: %{required(atom()) => term()}
  @type state :: term()

  @callback event_types() :: %{String.t() => map()}
  @callback init() :: state()
  @callback check(Envelope.t(), view()) :: :ok | {:error, term()}
  @callback fold(Envelope.t(), view()) :: state()

  @doc "Whom a key event binds its `pubkey` for, as `{holder, holding}`; nil when it binds none."
  @callback key_claim(Envelope.t()) :: {term(), term()} | nil
  @doc "The chapter's holdings of a raw public key, as `{holder, holding, live?}`."
  @callback key_holdings(state(), chapter :: String.t(), pubkey :: binary()) ::
              [{term(), term(), boolean()}]
  @doc "How the key audit classes this domain's keys. Default: `{slot, :revocable}`."
  @callback key_class() :: {atom(), :revocable | :irrevocable}

  @doc "The other domains' slots this one sees too, to read only (P12). Default: none."
  @callback reads() :: [atom()]

  @doc "The release this module is, for a domain that can be switched."
  @callback extension() :: %{:id => String.t(), optional(atom()) => term()}
  @doc "Whether an event only ends what was admitted before, so is taken while off. Default: no."
  @callback winds_down?(Envelope.t()) :: boolean()
  @doc "The switch's answer: whether `release` is enabled where `env` would act."
  @callback enabled?(state(), Envelope.t(), release :: map()) :: boolean()

  # Keys: required only of a domain with an event that carries a :pubkey (P8).
  # `extension/0`: of a switched domain. `enabled?/3`: of the switch.
  @optional_callbacks key_claim: 1,
                      key_holdings: 3,
                      key_class: 0,
                      reads: 0,
                      extension: 0,
                      winds_down?: 1,
                      enabled?: 3

  @required [event_types: 0, init: 0, check: 2, fold: 2]
  @key_required [key_claim: 1, key_holdings: 3]
  @none %{domains: [], types: %{}, owners: %{}, reads: %{}, switch: nil, switched: %{}}

  # -- registration ---------------------------------------------------------------

  @doc "Validates and publishes the configured domains; a bad one raises, naming itself."
  @spec register!() :: :ok
  def register! do
    domains = Application.get_env(:coop_substrate, :domains, [])

    Enum.reduce(domains, AdmissionGate.core_slots(), &claim_slot!/2)

    registered =
      Enum.reduce(domains, @none, fn {slot, module} = domain, acc ->
        types = types!(module)

        for type <- Map.keys(types),
            Map.has_key?(acc.types, type) or TypeRegistry.core?(type),
            do: invalid!("#{inspect(module)} (#{inspect(slot)}) redeclares #{type}")

        %{
          domains: acc.domains ++ [domain],
          types: Map.merge(acc.types, types),
          owners: Map.merge(acc.owners, Map.new(types, fn {type, _} -> {type, domain} end))
        }
      end)

    reads = Map.new(domains, &{elem(&1, 0), reads!(&1, domains)})
    registered = Map.merge(registered, Map.put(switch!(domains, reads), :reads, reads))
    :persistent_term.put(__MODULE__, registered)
  end

  defp reads!({slot, module}, domains) do
    reads = optional(module, :reads, [], [])

    for other <- reads,
        not Keyword.has_key?(domains, other),
        do:
          invalid!(
            "#{inspect(module)} (#{inspect(slot)}) reads slot #{inspect(other)}, which is not listed"
          )

    reads
  end

  defp switch!(domains, reads) do
    config = Application.get_env(:coop_substrate, :domain_switch, [])

    case config[:slots] || [] do
      [] ->
        %{switch: nil, switched: %{}}

      slots ->
        by = config[:by]
        switch = listed!(by, domains)
        require!(switch, enabled?: 3)

        # Switched off, neither could be turned on again.
        for slot <- slots,
            slot in [by | reads[by]],
            do: invalid!("the switch #{inspect(by)} cannot turn off #{inspect(slot)}, its own")

        %{switch: {by, switch}, switched: Map.new(slots, &{&1, release!(&1, domains)})}
    end
  end

  defp release!(slot, domains) do
    module = listed!(slot, domains)
    require!(module, extension: 0)
    module.extension()
  end

  defp listed!(slot, domains),
    do: domains[slot] || invalid!("slot #{inspect(slot)} is switched or switches, but not listed")

  defp optional(module, name, args, default) do
    if function_exported?(module, name, length(args)),
      do: apply(module, name, args),
      else: default
  end

  defp claim_slot!({slot, _module}, taken) do
    if slot in taken,
      do: invalid!("slot #{inspect(slot)} is already in use"),
      else: [slot | taken]
  end

  defp types!(module) do
    Code.ensure_loaded?(module) || invalid!("#{inspect(module)} is not in this release")
    require!(module, @required)
    types = module.event_types()
    if Enum.any?(types, &binds_key?/1), do: require!(module, @key_required)
    types
  end

  defp require!(module, callbacks) do
    for {name, arity} <- callbacks,
        not function_exported?(module, name, arity),
        do: invalid!("#{inspect(module)} lacks #{name}/#{arity}")
  end

  defp binds_key?({_type, %{payload: payload}}),
    do: :pubkey in (Map.values(payload.required) ++ Map.values(payload.optional))

  defp invalid!(why), do: raise(ArgumentError, "domain registration: " <> why)

  # -- the registered domains -----------------------------------------------------

  defp registered, do: :persistent_term.get(__MODULE__, @none)

  @doc "Every registered domain's event types, by name."
  def event_types, do: registered().types

  @doc "Whether a registered domain declares `type`."
  def owned?(type), do: Map.has_key?(registered().owners, type)

  @doc """
  The release each domain that names one runs, and whether it is switched, by slot. One
  that is not switched yet can already be decided on, so switching it need not stop it.
  """
  def releases do
    %{domains: domains, switched: switched} = registered()

    for {slot, module} <- domains, release = optional(module, :extension, [], nil), into: %{} do
      {slot, %{release: release, switched: Map.has_key?(switched, slot)}}
    end
  end

  @doc "Each registered domain's initial state, by slot."
  def init, do: Map.new(registered().domains, fn {slot, module} -> {slot, module.init()} end)

  # -- admission ------------------------------------------------------------------

  @doc """
  The owning domain's verdict on an event; `:ok` for a type no domain owns. The
  fold is tried too, so an event that could not be replayed is never written. A
  switched domain is asked only if it is on. Replay asks neither: what was
  admitted stays, whatever is off now.
  """
  def check(env, gate) do
    case registered().owners[env.type] do
      nil ->
        :ok

      {slot, module} ->
        guarded(slot, fn ->
          with :ok <- switched_on(slot, module, env, gate),
               do: verdict(module, env, view(slot, env, gate))
        end)
    end
  end

  # Only a plain `true` lets an event through.
  defp switched_on(slot, module, env, gate) do
    %{switch: switch, switched: switched} = registered()

    case switched do
      %{^slot => release} ->
        {by, decides} = switch

        if optional(module, :winds_down?, [env], false) == true or
             decides.enabled?(Map.fetch!(gate, by), env, release) == true,
           do: :ok,
           else: {:error, {:extension_not_enabled, release.id}}

      _ ->
        :ok
    end
  end

  defp verdict(module, env, view) do
    case module.check(env, view) do
      :ok ->
        _state = module.fold(env, view)
        :ok

      {:error, _reason} = refusal ->
        refusal
    end
  end

  # The log names the failure and where, never its message or arguments: those
  # can hold the event's payload.
  defp guarded(slot, fun) do
    fun.()
  catch
    kind, reason ->
      failure =
        if kind == :error, do: inspect(Exception.normalize(kind, reason).__struct__), else: kind

      Logger.error("domain #{inspect(slot)} failed: #{failure} #{location(__STACKTRACE__)}")
      {:error, {:domain_failed, slot}}
  end

  defp location([{module, name, args, _info} | _]) do
    arity = if is_list(args), do: length(args), else: args
    "in " <> Exception.format_mfa(module, name, arity)
  end

  defp location(_stacktrace), do: ""

  @doc "The gate after an admitted event; unchanged for a type no domain owns."
  def fold(env, gate) do
    case registered().owners[env.type] do
      nil -> gate
      {slot, module} -> %{gate | slot => module.fold(env, view(slot, env, gate))}
    end
  end

  defp view(slot, %{chapter_id: chapter}, gate) do
    gate
    |> Map.take([slot | registered().reads[slot]])
    |> Map.put(
      :role_keys,
      Map.filter(gate.role_keys, &match?({{^chapter, _role}, _keys}, &1))
    )
  end

  # -- the chapter key fence ------------------------------------------------------

  @doc """
  The `{holder, holding}` a domain's key event claims, or nil. Both carry the
  slot, so no domain can pass as another or as the core.
  """
  def key_claim(env) do
    with {slot, module} <- key_domain(env.type),
         {holder, holding} <- module.key_claim(env),
         do: {{:domain, slot, holder}, {:domain, slot, holding}}
  end

  @doc "Every domain's holdings of `pubkey` in `chapter`, as `{holder, holding}`."
  def key_holdings(gate, chapter, pubkey) do
    for {slot, _module} = domain <- registered().domains,
        {holder, holding, _live?} <- holdings(domain, gate, chapter, pubkey),
        do: {{:domain, slot, holder}, {:domain, slot, holding}}
  end

  @doc "Whether a domain says its holding still binds `pubkey` in `chapter`."
  def key_live?(gate, chapter, pubkey, {:domain, slot, holding}) do
    {slot, registered().domains[slot]}
    |> holdings(gate, chapter, pubkey)
    |> Enum.any?(&match?({_holder, ^holding, true}, &1))
  end

  @doc "The key audit's class of a domain's key event, and whether the ledger can revoke it."
  def key_class(type) do
    {slot, module} = key_domain(type)
    if function_exported?(module, :key_class, 0), do: module.key_class(), else: {slot, :revocable}
  end

  defp key_domain(type) do
    with {_slot, module} = domain <- registered().owners[type],
         do: if(function_exported?(module, :key_claim, 1), do: domain)
  end

  defp holdings(domain, gate, chapter, {:bytes, pubkey}),
    do: holdings(domain, gate, chapter, pubkey)

  defp holdings({slot, module}, gate, chapter, pubkey) do
    if function_exported?(module, :key_holdings, 3),
      do: module.key_holdings(Map.fetch!(gate, slot), chapter, pubkey),
      else: []
  end
end
