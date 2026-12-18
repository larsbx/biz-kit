defmodule StorefrontHost.Server do
  @moduledoc """
  A home's store in an Agent and `StorefrontHost.Web` on Bandit, supervised
  together (`port: 0` picks a free port; `port/1` reads it back). By default
  it is the demo store; `:seller` and `:release` make it another home's,
  selling that one release in `:forms` (`["extension"]` by default), and
  `:keypair` its signing key. `:member` is
  the membership certificate it serves and carries in its feed (none by
  default).
  """
  use Supervisor

  alias StorefrontHost.Demo

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    store = {:global, {__MODULE__, make_ref()}}
    pair = Keyword.get_lazy(opts, :keypair, &Demo.keypair/0)
    seller = Keyword.get(opts, :seller, Demo.seller())
    release = Keyword.get(opts, :release, Demo.release())
    forms = Keyword.get(opts, :forms, ["extension"])

    Supervisor.init(
      [
        %{
          id: :store,
          start:
            {Agent, :start_link,
             [fn -> Demo.published(pair, seller, release, forms) end, [name: store]]}
        },
        Supervisor.child_spec(
          {Bandit,
           plug:
             {StorefrontHost.Web,
              store: store, actor: seller, sign: Demo.signer(pair), member: opts[:member]},
           ip: Keyword.get(opts, :ip, {127, 0, 0, 1}),
           port: Keyword.get(opts, :port, 4000)},
          id: :http
        )
      ],
      strategy: :rest_for_one
    )
  end

  @doc "The port the server listens on."
  def port(server) do
    {:http, pid, _, _} = server |> Supervisor.which_children() |> List.keyfind(:http, 0)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)
    port
  end
end
