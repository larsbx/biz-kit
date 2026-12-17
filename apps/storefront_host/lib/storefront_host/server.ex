defmodule StorefrontHost.Server do
  @moduledoc """
  The demo store in an Agent and `StorefrontCore.Web` on Bandit, supervised
  together (`port: 0` picks a free port; `port/1` reads it back).
  """
  use Supervisor

  alias StorefrontHost.Demo

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    store = {:global, {__MODULE__, make_ref()}}
    pair = Keyword.get_lazy(opts, :keypair, &Demo.keypair/0)

    Supervisor.init(
      [
        %{id: :store, start: {Agent, :start_link, [fn -> Demo.store(pair) end, [name: store]]}},
        Supervisor.child_spec(
          {Bandit,
           plug: {StorefrontCore.Web, store: store},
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
