defmodule StorefrontCore.Web do
  @moduledoc """
  The storefront for a buyer with only a browser (B1): a thin Plug layer over
  `StorefrontCore`, holding the store in the `:store` Agent a host starts.

      GET  /                         the shown pages, each with its quote
      GET  /keys.json                the seller's verification keys (W6)
      POST /checkout                 release, holder: start and charge an order
      POST /orders/:id/entitlement   token: the entitlement document (W4, W6)
      GET  /verify                   a one-file page that checks an entitlement in
                                     the browser (W6), with no network access

  The order id and token are fresh random values; the token is shown once,
  on the checkout's response, and travels only in request bodies, never in
  a URL. Every value written into HTML is escaped. `:today` (default
  `Date.utc_today/0`) is the issue date. `:commit` (default: none) is called
  with the store after each change, in the store's process and before the
  response is sent, so a host that writes it to disk never answers with a
  sale it could lose.
  """

  use Plug.Router, copy_opts_to_assign: :storefront

  alias Plug.HTML

  @verify Path.expand("../../priv/static/verify.html", __DIR__)
  @external_resource @verify
  @verify_html File.read!(@verify)
  @verify_csp "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; " <>
                "connect-src 'none'; form-action 'none'; base-uri 'none'"

  plug(Plug.Parsers, parsers: [:urlencoded], pass: ["*/*"])
  plug(:match)
  plug(:dispatch)

  @impl true
  def init(opts),
    do: opts |> Keyword.put_new(:today, &Date.utc_today/0) |> Keyword.put_new(:commit, &commit/1)

  @impl true
  def call(conn, opts), do: super(conn, opts)

  get "/" do
    pages = Agent.get(conn.assigns.storefront[:store], &StorefrontCore.catalogue/1)

    html(
      conn,
      200,
      "Storefront",
      Enum.map_join(pages, &page/1) <>
        ~s(<p><a href="/verify">Check an entitlement in your browser</a></p>)
    )
  end

  get "/verify" do
    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("content-security-policy", @verify_csp)
    |> put_resp_header("referrer-policy", "no-referrer")
    |> send_resp(200, @verify_html)
  end

  get "/keys.json" do
    keys = Agent.get(conn.assigns.storefront[:store], &StorefrontCore.keys/1)
    json(conn, 200, Map.new(keys, fn {id, key} -> {id, Base.encode64(key)} end))
  end

  post "/checkout" do
    id = random(16)
    token = random(32)

    %{"release" => release, "holder" => holder} =
      Map.merge(%{"release" => nil, "holder" => nil}, conn.body_params)

    result =
      Agent.get_and_update(conn.assigns.storefront[:store], fn store ->
        case StorefrontCore.checkout(store, release, holder, id, token) do
          {:ok, store} ->
            {store, event} = StorefrontCore.pay(store, id, conn.assigns.storefront[:today].())
            :ok = conn.assigns.storefront[:commit].(store)
            {{:ok, event}, store}

          error ->
            {error, store}
        end
      end)

    case result do
      {:ok, event} ->
        html(conn, 200, "Order", order(id, token, holder, event))

      {:error, :hidden} ->
        html(conn, 404, "Not sold", "<p>This release is not for sale.</p>")

      {:error, _} ->
        html(conn, 422, "Refused", "<p>Give a holder name of 1 to 200 printable characters.</p>")
    end
  end

  post "/orders/:id/entitlement" do
    token = conn.body_params["token"]

    result =
      Agent.get_and_update(conn.assigns.storefront[:store], fn store ->
        if is_binary(token) and StorefrontCore.authorized?(store, id, token) do
          {store, _} = StorefrontCore.reconcile(store, id, conn.assigns.storefront[:today].())
          :ok = conn.assigns.storefront[:commit].(store)
          {StorefrontCore.deliver(store, id, token), store}
        else
          {{:error, :token}, store}
        end
      end)

    case result do
      {:ok, doc} -> json(conn, 200, doc)
      {:error, :token} -> json(conn, 403, %{"error" => "token"})
      {:error, :unready} -> json(conn, 409, %{"error" => "unready"})
    end
  end

  match _ do
    send_resp(conn, 404, "not found")
  end

  defp commit(_store), do: :ok

  defp page(p) do
    """
    <article><h2>#{esc(p.name)}</h2><p>#{esc(p.summary)}</p>
    <p>#{money(p.quote.total, p.quote.currency)} #{esc(p.quote.currency)} (fee #{money(p.quote.fee, p.quote.currency)})</p>
    <p>Evidence: I#{p.stage}#{if p.unreviewed, do: " · unreviewed", else: ""} · lock #{esc(p.lock)}</p>
    <form method="post" action="/checkout"><input type="hidden" name="release" value="#{esc(p.release)}">
    <label>Holder <input name="holder" required maxlength="200"></label><button>Buy</button></form></article>
    """
  end

  defp order(id, token, holder, event) do
    """
    <p data-order="#{esc(id)}" data-token="#{esc(token)}">Order #{esc(id)} for #{esc(holder)}: #{esc(Atom.to_string(event))}.</p>
    <p>Keep this token; it is shown once: <code>#{esc(token)}</code></p>
    <form method="post" action="/orders/#{esc(id)}/entitlement"><input type="hidden" name="token" value="#{esc(token)}">
    <button>Download entitlement</button></form>
    """
  end

  # ISO 4217 minor units: the amount the adapter charges, shown as the buyer reads it.
  @zero ~w(BIF CLP DJF GNF ISK JPY KMF KRW PYG RWF UGX UYI VND VUV XAF XOF XPF)
  @three ~w(BHD IQD JOD KWD LYD OMR TND)

  defp money(minor, currency) when currency in @zero, do: Integer.to_string(minor)
  defp money(minor, currency) when currency in @three, do: decimal(minor, 3)
  defp money(minor, _currency), do: decimal(minor, 2)

  defp decimal(minor, places) do
    unit = Integer.pow(10, places)

    "#{div(minor, unit)}.#{minor |> rem(unit) |> Integer.to_string() |> String.pad_leading(places, "0")}"
  end

  defp esc(value), do: value |> HTML.html_escape() |> IO.iodata_to_binary()

  defp random(bytes),
    do: bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp html(conn, status, title, body) do
    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, "<!doctype html><title>#{esc(title)}</title><main>#{body}</main>")
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, Jason.encode!(body))
  end
end
