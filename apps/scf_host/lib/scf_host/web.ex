defmodule ScfHost.Router do
  @moduledoc false
  use Plug.Router
  alias CoopSubstrate.{Scf, ULID}
  alias ScfHost.{Auth, Commands, HTML, Pieces, Reports}

  plug :match
  plug :dispatch

  get "/healthz", do: send_resp(conn, 200, "scf-host\n")

  get "/login", do: page(conn, :title_login, HTML.login(conn.assigns.locale), "—")

  post "/login" do
    l = conn.assigns.locale
    # Sign-in renews the session; an explicitly chosen language carries over.
    chosen = get_session(conn, "lang")

    case Auth.login(conn, conn.body_params["token"]) do
      {:ok, conn} ->
        conn = if chosen, do: put_session(conn, "lang", chosen), else: conn
        redirect(conn, "/journal")

      {:error, :totp_locked} ->
        page(conn, :title_login_refused, HTML.login(l, :totp_locked), "—", 429)

      _ ->
        page(conn, :title_login_refused, HTML.login(l, :invalid_credentials), "—", 401)
    end
  end

  post "/logout" do
    Plug.CSRFProtection.delete_csrf_token()
    conn |> configure_session(drop: true) |> redirect("/login")
  end

  get "/", do: redirect(conn, "/journal")

  get "/journal" do
    protected(conn, fn conn, _ctx, book ->
      l = conn.assigns.locale
      q = conn.query_params
      rows = Reports.journal(book, q)

      body =
        HTML.journal_filter(l, q, Reports.journal_codes(book)) <>
          HTML.journal(l, rows, ULID.generate(), book.open_year)

      page(conn, :title_journal, body, book)
    end)
  end

  get "/ecriture" do
    protected(conn, fn conn, _ctx, book ->
      page(conn, :title_entry, HTML.entry_form(conn.assigns.locale, ULID.generate()), book)
    end)
  end

  get "/grand-livre" do
    protected(conn, fn conn, _ctx, book ->
      body = HTML.grand_livre(conn.assigns.locale, Reports.grand_livre(book, conn.query_params))
      page(conn, :title_grand_livre, body, book)
    end)
  end

  get "/plan-comptable" do
    protected(conn, fn conn, _ctx, book ->
      page(conn, :title_chart, HTML.chart(conn.assigns.locale, Reports.chart(book)), book)
    end)
  end

  get "/recettes" do
    protected(conn, fn conn, _ctx, book ->
      body =
        HTML.invoices(
          conn.assigns.locale,
          Reports.invoices(book),
          ULID.generate(),
          book.open_year
        )

      page(conn, :title_invoices, body, book)
    end)
  end

  post "/recettes/:seq/comptabiliser" do
    command(
      conn,
      Map.merge(conn.body_params, %{"kind" => "recognition", "invoice" => seq}),
      "/recettes"
    )
  end

  post "/ecriture" do
    protected(conn, fn conn, ctx, book ->
      case submit(ctx, book, Map.put(conn.body_params, "kind", "entry")) do
        :ok ->
          redirect(conn, "/journal")

        {:error, reason} ->
          l = conn.assigns.locale
          id = conn.body_params["command_id"]
          id = if is_binary(id), do: id, else: ULID.generate()
          body = HTML.error(l, reason) <> HTML.entry_form(l, id, conn.body_params)
          page(conn, :title_entry, body, book, 422)
      end
    end)
  end

  post "/journal/:seq/contrepasser" do
    command(
      conn,
      Map.merge(conn.body_params, %{"kind" => "reversal", "target" => seq}),
      "/journal"
    )
  end

  get "/balance" do
    protected(conn, fn conn, _ctx, book ->
      body = HTML.balance(conn.assigns.locale, Reports.statements(book, conn.query_params))
      page(conn, :title_balance, body, book)
    end)
  end

  get "/etats" do
    protected(conn, fn conn, _ctx, book ->
      statements = Reports.statements(book, conn.query_params)
      l = conn.assigns.locale

      body =
        HTML.statements(l, statements, ULID.generate(), book.open_year) <>
          HTML.closures(l, Reports.closures(book))

      page(conn, :title_statements, body, book)
    end)
  end

  post "/cloture", do: command(conn, Map.put(conn.body_params, "kind", "close"), "/etats")

  get "/pieces/:hex" do
    protected(conn, fn conn, _ctx, book ->
      case Pieces.fetch(book, hex) do
        {:ok, id, bytes} -> Pieces.respond(conn, id, bytes)
        :error -> send_resp(conn, 404, ScfHost.I18n.t(conn.assigns.locale, :piece_not_found))
      end
    end)
  end

  get "/tva" do
    protected(conn, fn conn, _ctx, book ->
      today = Reports.local_today(Scf.clock_ms())
      params = Map.put_new(conn.query_params, "mois", Calendar.strftime(today, "%Y-%m"))
      l = conn.assigns.locale

      body =
        HTML.tva(l, Reports.statements(book, params)) <>
          HTML.tva_calculator(l, conn.query_params, Reports.tva_calc(conn.query_params), today)

      page(conn, :title_tva, body, book)
    end)
  end

  match _, do: send_resp(conn, 404, "Not found")

  defp command(conn, params, back) do
    protected(conn, fn conn, ctx, book ->
      case submit(ctx, book, params) do
        :ok ->
          redirect(conn, back)

        {:error, reason} ->
          page(
            conn,
            :title_refused,
            HTML.refused(conn.assigns.locale, reason, back),
            book,
            422
          )
      end
    end)
  end

  @doc false
  # Preserve the console and JSON API's status-only contract.
  def submit(ctx, book, params) do
    case submit_with_receipt(ctx, book, params) do
      {:ok, _event} -> :ok
      {:error, _} = error -> error
    end
  end

  @doc false
  # The Log returns the admitted event, including on exact retries.
  def submit_with_receipt(ctx, book, params) do
    with {:ok, params} <- Pieces.from_upload(params),
         {:ok, type, id, attrs} <- Commands.build(params, book),
         {:ok, event} <- Scf.post(ctx, type, id, attrs, Auth.server()) do
      {:ok, event}
    else
      {:error, {:reject, _, reason}} -> {:error, reason}
      {:error, _} = error -> error
    end
  end

  defp protected(conn, fun) do
    with {:ok, ctx} <- Auth.session_context(conn),
         {:ok, book} <- Scf.book(ctx, Auth.server()) do
      fun.(conn, ctx, book)
    else
      _ -> conn |> configure_session(drop: true) |> redirect("/login")
    end
  end

  # `book` is the signed book (its standing heads the page), or "—" before sign-in.
  defp page(conn, title_key, body, book, status \\ 200) do
    status_strip =
      if is_map(book), do: Reports.status(book) |> Map.put(:now_ms, Scf.clock_ms()), else: nil

    html = HTML.page(conn.assigns.locale, title_key, body, status_strip, conn.request_path)
    conn |> put_resp_content_type("text/html") |> send_resp(status, html)
  end

  defp redirect(conn, path), do: conn |> put_resp_header("location", path) |> send_resp(303, "")
end

defmodule ScfHost.API do
  @moduledoc """
  JSON API under `/api/v1`, authenticated by `Authorization: Bearer <token>`
  (no cookies, so no CSRF). Same commands and views as the console.

      GET  /api/v1/journal?du=&au=&journal=
      GET  /api/v1/book                (standing, clôtures, accountant, invoices)
      GET  /api/v1/grand-livre?compte=411&du=&au=
      GET  /api/v1/statements?from=YYYY-MM-DD&to=YYYY-MM-DD   (or mois=YYYY-MM)
      POST /api/v1/commands   {"kind": "entry"|"reversal"|"recognition"|"close",
                               "command_id": ..., ...}
  """
  import Plug.Conn
  alias CoopSubstrate.Scf
  alias ScfHost.{Auth, Pieces, Reports, Router}

  def call(%{path_info: ["api", "v1" | path]} = conn) do
    with {:ok, ctx} <- Auth.api_context(conn),
         {:ok, book} <- Scf.book(ctx, Auth.server()) do
      route(conn.method, path, conn, ctx, book)
    else
      {:error, :authentication_required} -> json(conn, 401, %{error: "authentication_required"})
      {:error, reason} -> json(conn, 403, %{error: inspect(reason)})
    end
    |> halt()
  end

  def call(conn), do: conn

  defp route("GET", ["journal"], conn, _, book),
    do:
      json(conn, 200, %{
        entity_id: book.entity_id,
        open_year: book.open_year,
        journal: Reports.journal(book, conn.query_params)
      })

  defp route("GET", ["book"], conn, _, book),
    do: json(conn, 200, Map.put(Reports.status(book), :invoices, Reports.invoices(book)))

  defp route("GET", ["grand-livre"], conn, _, book),
    do: json(conn, 200, Reports.grand_livre(book, conn.query_params))

  defp route("GET", ["statements"], conn, _, book),
    do: json(conn, 200, Reports.statements(book, conn.query_params))

  defp route("PUT", ["pieces"], conn, _, _) do
    with {:ok, bytes, conn} <- read_body(conn, length: Pieces.limit() + 1),
         [claimed] <- get_req_header(conn, "x-content-sha256"),
         {:ok, hex} <- Pieces.store(bytes, claimed) do
      json(conn, 201, %{sha256: hex})
    else
      {:more, _, conn} -> json(conn, 413, %{error: "too_large"})
      {:error, reason} when is_atom(reason) -> json(conn, 422, %{error: Atom.to_string(reason)})
      _ -> json(conn, 422, %{error: "invalid_digest"})
    end
  end

  defp route("GET", ["pieces", hex], conn, _, book) do
    case Pieces.fetch(book, hex) do
      {:ok, id, bytes} -> Pieces.respond(conn, id, bytes)
      :error -> json(conn, 404, %{error: "not_found"})
    end
  end

  defp route("POST", ["commands"], conn, ctx, book) do
    case Router.submit(ctx, book, conn.body_params) do
      :ok ->
        json(conn, 201, %{status: "admitted"})

      {:error, {:invalid_entry, errors}} ->
        json(conn, 422, %{error: "invalid_entry", details: Enum.map(errors, &inspect/1)})

      {:error, reason} ->
        json(conn, 422, %{error: inspect(reason)})
    end
  end

  defp route(_, _, conn, _, _), do: json(conn, 404, %{error: "not_found"})

  defp json(conn, status, body),
    do:
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(Reports.to_json(body)))
end

defmodule ScfHost.Web do
  @moduledoc "Console (session + CSRF) and API (bearer) in one endpoint, behind strict headers."
  use Plug.Builder

  plug(:secret)
  plug(:headers)
  # MCP reads its own body (a base64 pièce exceeds the form parsers' bound).
  plug(:mcp)

  plug(Plug.Parsers,
    parsers: [:urlencoded, {:multipart, length: 9_000_000}, :json],
    pass: ["application/octet-stream"],
    length: 262_144,
    json_decoder: Jason
  )

  plug(:api)

  plug(Plug.Session,
    store: :cookie,
    key: "_scf_console",
    signing_salt: "scf-sign-v1",
    encryption_salt: "scf-encrypt-v1",
    secure: true,
    http_only: true,
    same_site: "Strict",
    max_age: 14_400
  )

  plug(:fetch_session)
  plug(:fetch_query_params)
  plug(Plug.CSRFProtection)
  plug(:locale)
  plug(ScfHost.Router)

  def mcp(conn, _), do: ScfHost.MCP.call(conn)
  def api(conn, _), do: ScfHost.API.call(fetch_query_params(conn))
  # French, Arabic or English: ?lang (remembered), session, Accept-Language.
  def locale(conn, _) do
    query = conn.query_params["lang"]

    l =
      ScfHost.I18n.negotiate(
        query,
        get_session(conn, "lang"),
        conn |> get_req_header("accept-language") |> List.first()
      )

    conn =
      if ScfHost.I18n.parse(query), do: put_session(conn, "lang", Atom.to_string(l)), else: conn

    assign(conn, :locale, l)
  end

  def secret(conn, _), do: %{conn | secret_key_base: ScfHost.Auth.settings().secret_key_base}

  def headers(conn, _) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header(
      "content-security-policy",
      "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
    )
  end
end
