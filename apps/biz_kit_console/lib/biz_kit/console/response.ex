defmodule BizKit.Console.Response do
  @moduledoc "Responses of a server-rendered console: strict headers, 303 redirects, HTML pages."

  import Plug.Conn

  @csp "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; " <>
         "frame-ancestors 'none'; base-uri 'none'"

  @doc "The default policy: no scripts, no framing, inline styles, forms to self only."
  def default_csp, do: @csp

  @doc "No caching, no sniffing, no referrer, and `csp` (default `default_csp/0`)."
  @spec lockdown(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def lockdown(conn, csp \\ @csp) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("content-security-policy", csp)
  end

  @doc "303 See Other to `path`: after a form post, the browser GETs the next page."
  @spec redirect(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def redirect(conn, path), do: conn |> put_resp_header("location", path) |> send_resp(303, "")

  @doc "Send an HTML document."
  @spec html(Plug.Conn.t(), iodata(), non_neg_integer()) :: Plug.Conn.t()
  def html(conn, body, status \\ 200),
    do: conn |> put_resp_content_type("text/html") |> send_resp(status, body)
end
