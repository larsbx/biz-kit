defmodule StorefrontHost.Server do
  @moduledoc """
  A home's store in an Agent and `StorefrontHost.Web` on Bandit, supervised
  together (`port: 0` picks a free port; `port/1` reads it back). By default
  it is the demo store; `:seller` and `:release` make it another home's,
  selling that one release in `:forms` (`["extension"]` by default), and
  `:keypair` its signing key. Selling in `"standalone"` form while its own
  membership is active, it builds its package at start (a durable home
  keeps it) and serves it with a runtime licence to each buyer of a sale
  made while it was a member (`StorefrontHost.Standalone`). `:member` is
  the membership certificate it serves and carries in its feed (none by
  default), or a function of the home's public key that returns it.

  With `:dir` the home is durable (gate N1, `StorefrontHost.Durable`): its
  key and store live in that directory, every sale is written there before
  it is answered, and the store's process, restarted, reads it back. A
  directory used before keeps its key and sales; `:keypair` is then ignored.
  A directory whose store does not decode is refused.
  """
  use Supervisor

  alias StorefrontHost.{Demo, Durable}

  def start_link(opts) do
    case opts[:dir] do
      nil ->
        Supervisor.start_link(__MODULE__, opts)

      dir ->
        with {:ok, %{pair: pair}} <- Durable.open(dir, &seed(&1, opts)),
             do: Supervisor.start_link(__MODULE__, Keyword.put(opts, :keypair, pair))
    end
  end

  @impl true
  def init(opts) do
    store = {:global, {__MODULE__, make_ref()}}
    pair = Keyword.get_lazy(opts, :keypair, &Demo.keypair/0)
    seller = Keyword.get(opts, :seller, Demo.seller())

    member =
      case opts[:member] do
        issue when is_function(issue, 1) -> issue.(pair.public)
        cert -> cert
      end

    {load, commit} =
      case opts[:dir] do
        nil -> {fn -> seed(pair, opts) end, fn _ -> :ok end}
        dir -> {fn -> Durable.store!(dir, pair) end, &Durable.commit(dir, &1)}
      end

    Supervisor.init(
      [
        %{
          id: :store,
          start: {Agent, :start_link, [load, [name: store]]}
        },
        Supervisor.child_spec(
          {Bandit,
           plug:
             {StorefrontHost.Web,
              store: store,
              actor: seller,
              sign: Demo.signer(pair),
              member: member,
              revocations: opts[:revocations],
              commit: commit,
              standalone:
                StorefrontHost.Standalone.offer(
                  seller,
                  pair.public,
                  Keyword.get(opts, :release, Demo.release()),
                  Keyword.get(opts, :forms, ["extension"]),
                  member,
                  Date.utc_today(),
                  opts[:dir],
                  Keyword.get(opts, :trust, Demo.trust())
                )},
           ip: Keyword.get(opts, :ip, {127, 0, 0, 1}),
           port: Keyword.get(opts, :port, 4000)},
          id: :http
        )
      ],
      strategy: :rest_for_one
    )
  end

  defp seed(pair, opts),
    do:
      Demo.published(
        pair,
        Keyword.get(opts, :seller, Demo.seller()),
        Keyword.get(opts, :release, Demo.release()),
        Keyword.get(opts, :forms, ["extension"])
      )

  @doc "The home's public signing key."
  def public(server) do
    {:store, store, _, _} = server |> Supervisor.which_children() |> List.keyfind(:store, 0)
    Agent.get(store, &StorefrontCore.keys(&1)[&1.shop.key_id])
  end

  @doc "The port the server listens on."
  def port(server) do
    {:http, pid, _, _} = server |> Supervisor.which_children() |> List.keyfind(:http, 0)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)
    port
  end
end
