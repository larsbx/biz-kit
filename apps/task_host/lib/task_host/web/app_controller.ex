defmodule TaskHost.Web.AppController do
  @moduledoc """
  The minimal web view for the first workflow (docs/architecture/2026-10-18-decide.md):
  a project's tasks and pending suggestions from the feed, with accept and
  decline signed by the browser's device key. Static files from
  `priv/static/app`; only the files listed here are served.
  """

  use Phoenix.Controller, formats: [:html]

  import Plug.Conn

  @files %{
    "index.html" => "text/html",
    "app.js" => "text/javascript",
    "presentation.js" => "text/javascript",
    "presentation.css" => "text/css",
    "components.js" => "text/javascript",
    "components.css" => "text/css",
    "cbor.js" => "text/javascript",
    "device.js" => "text/javascript",
    "view.js" => "text/javascript",
    "operations.html" => "text/html",
    "operations.js" => "text/javascript",
    "operations-view.js" => "text/javascript",
    "operations.css" => "text/css",
    "knowledge.html" => "text/html",
    "knowledge.js" => "text/javascript",
    "knowledge-view.js" => "text/javascript",
    "knowledge.css" => "text/css",
    "project-knowledge.js" => "text/javascript",
    "project-knowledge.css" => "text/css",
    "layout.js" => "text/javascript",
    "divider.js" => "text/javascript",
    "tiles.js" => "text/javascript",
    "tiles.css" => "text/css",
    "operations-tiles.js" => "text/javascript",
    "project-tiles.js" => "text/javascript",
    "assistant-host.js" => "text/javascript",
    "prefill.js" => "text/javascript",
    "drilldown.js" => "text/javascript",
    "assistant.js" => "text/javascript",
    "assistant.css" => "text/css"
  }

  def index(conn, _params), do: serve(conn, "index.html")
  def operations(conn, _params), do: serve(conn, "operations.html")
  def knowledge(conn, _params), do: serve(conn, "knowledge.html")

  def file(conn, %{"file" => file}) when is_map_key(@files, file), do: serve(conn, file)
  def file(conn, _params), do: send_resp(conn, 404, "")

  defp serve(conn, file) do
    conn
    |> put_resp_content_type(@files[file])
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_header(
      "content-security-policy",
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'"
    )
    |> send_file(200, Application.app_dir(:task_host, Path.join("priv/static/app", file)))
  end
end
