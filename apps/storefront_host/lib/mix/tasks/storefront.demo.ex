defmodule Mix.Tasks.Storefront.Demo do
  @shortdoc "Runs the storefront demo on localhost"
  @moduledoc """
  Starts the demo storefront (`StorefrontHost.Server`) and keeps it running.

      mix storefront.demo [--port 4000]

  Open the URL, buy as any holder name, keep the token, download the
  entitlement, then save `/keys.json` and check the entitlement offline with
  `mix storefront.verify`. Payments use the test adapter; nothing is charged.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [port: :integer])
    Mix.Task.run("app.start")
    {:ok, server} = StorefrontHost.Server.start_link(port: Keyword.get(opts, :port, 4000))
    url = "http://localhost:#{StorefrontHost.Server.port(server)}"

    Mix.shell().info("""
    Storefront demo: #{url}  (test payments only; Ctrl-C twice to stop)

      1. Open #{url}, give a holder name and press Buy. Note the lock on the page.
      2. Press "Download entitlement" and save the JSON as entitlement.json.
      3. Save #{url}/keys.json as keys.json.
      4. Offline: mix storefront.verify entitlement.json keys.json --holder NAME --lock LOCK
    """)

    Process.sleep(:infinity)
  end
end
