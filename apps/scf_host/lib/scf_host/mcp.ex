defmodule ScfHost.MCP do
  @moduledoc """
  The SCF book as an MCP server: stateless Streamable HTTP (JSON responses,
  no SSE) at `POST /mcp`, authenticated by the API bearer token, exactly as
  `/api/v1`. Every write is a signed command through `ScfHost.Router.submit/3`,
  so the Log's admission rules, the accountant's grant and idempotency by
  `command_id` apply unchanged. Tools: `ScfHost.MCP.Tools`.

      claude mcp add --transport http scf https://<host>/mcp \\
        --header "Authorization: Bearer <SCF API token>"
  """
  import Plug.Conn
  alias CoopSubstrate.Scf
  alias ScfHost.{Auth, MCP.Tools}

  @versions ~w(2025-11-25 2025-06-18 2025-03-26)
  # A base64 pièce of the 8 MiB custody limit, plus its JSON-RPC envelope.
  @max_body 12_000_000

  def call(%{path_info: ["mcp"]} = conn) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    cond do
      not valid_origin?(conn) -> send_resp(conn, 403, "")
      conn.method != "POST" -> conn |> put_resp_header("allow", "POST") |> send_resp(405, "")
      true -> post(conn)
    end
    |> halt()
  end

  def call(conn), do: conn

  defp post(conn) do
    with {:ok, ctx} <- Auth.api_context(conn),
         :ok <- protocol_header(conn),
         :ok <- content_type(conn),
         {:ok, raw, conn} <- read_body(conn, length: @max_body + 1, read_timeout: 15_000),
         true <- byte_size(raw) <= @max_body do
      case Jason.decode(raw) do
        {:ok, message} -> rpc(conn, message, ctx)
        {:error, _} -> rpc_error(conn, 400, nil, -32700, "Parse error")
      end
    else
      {:error, :authentication_required} ->
        conn
        |> put_resp_header("www-authenticate", ~s(Bearer realm="scf"))
        |> json(401, %{error: "authentication_required"})

      {:error, :unsupported_protocol} ->
        json(conn, 400, %{error: "unsupported_protocol"})

      {:error, :unsupported_media_type} ->
        json(conn, 415, %{error: "unsupported_media_type"})

      {:more, _, conn} ->
        send_resp(conn, 413, "")

      false ->
        send_resp(conn, 413, "")

      {:error, _} ->
        rpc_error(conn, 400, nil, -32600, "Invalid request")
    end
  end

  defp rpc(conn, %{"jsonrpc" => "2.0", "id" => id, "method" => method} = m, ctx)
       when (is_binary(id) or is_integer(id)) and is_binary(method) and
              not is_map_key(m, "result") and not is_map_key(m, "error"),
       do: reply(conn, id, method, Map.get(m, "params", %{}), ctx)

  defp rpc(conn, %{"jsonrpc" => "2.0", "method" => "notifications/" <> _} = m, _)
       when not is_map_key(m, "id"),
       do: send_resp(conn, 202, "")

  defp rpc(conn, _, _), do: rpc_error(conn, 400, nil, -32600, "Invalid request")

  defp reply(conn, id, "initialize", %{"protocolVersion" => requested}, _)
       when is_binary(requested) do
    rpc_result(conn, id, %{
      protocolVersion: if(requested in @versions, do: requested, else: hd(@versions)),
      capabilities: %{tools: %{}},
      serverInfo: %{name: "scf", title: "SCF accounting (Algeria)", version: "0.1.0"},
      instructions: Tools.instructions()
    })
  end

  defp reply(conn, id, "ping", p, _) when is_map(p), do: rpc_result(conn, id, %{})

  defp reply(conn, id, "tools/list", p, _) when is_map(p),
    do: rpc_result(conn, id, %{tools: Tools.list()})

  defp reply(conn, id, "tools/call", %{"name" => name} = p, ctx) when is_binary(name) do
    args = Map.get(p, "arguments", %{})

    # Read under current authority on every call: a revoked grant stops here.
    with true <- is_map(args) || {:error, :invalid_arguments},
         {:ok, book} <- Scf.book(ctx, Auth.server()) do
      Tools.call(name, args, ctx, book)
    end
    |> case do
      {:ok, result} ->
        rpc_result(conn, id, %{
          structuredContent: result,
          content: [%{type: "text", text: Jason.encode!(result)}]
        })

      {:error, :unknown_tool} ->
        rpc_error(conn, 200, id, -32602, "Unknown tool: #{name}")

      {:error, {:invalid_arguments, detail}} ->
        rpc_error(conn, 200, id, -32602, "Invalid arguments: #{detail}")

      {:error, :invalid_arguments} ->
        rpc_error(conn, 200, id, -32602, "Invalid arguments")

      {:error, reason} ->
        rpc_result(conn, id, %{
          isError: true,
          content: [%{type: "text", text: Tools.explain(reason)}]
        })
    end
  end

  defp reply(conn, id, method, _, _) when method in ~w(initialize ping tools/list tools/call),
    do: rpc_error(conn, 200, id, -32602, "Invalid params")

  defp reply(conn, id, _, _, _), do: rpc_error(conn, 200, id, -32601, "Method not found")

  # Browsers send Origin; a page on another site must not drive the book
  # (DNS rebinding). Non-browser clients send none.
  defp valid_origin?(conn) do
    case get_req_header(conn, "origin") do
      [] -> true
      [origin] -> origin == "#{conn.scheme}://#{conn.host}"
      _ -> false
    end
  end

  defp protocol_header(conn) do
    case get_req_header(conn, "mcp-protocol-version") do
      [] -> :ok
      [v] when v in @versions -> :ok
      _ -> {:error, :unsupported_protocol}
    end
  end

  defp content_type(conn) do
    with [header] <- get_req_header(conn, "content-type"),
         {:ok, "application", "json", _} <- Plug.Conn.Utils.media_type(header) do
      :ok
    else
      _ -> {:error, :unsupported_media_type}
    end
  end

  defp rpc_result(conn, id, result),
    do: json(conn, 200, %{jsonrpc: "2.0", id: id, result: result})

  defp rpc_error(conn, status, id, code, message),
    do: json(conn, status, %{jsonrpc: "2.0", id: id, error: %{code: code, message: message}})

  defp json(conn, status, value),
    do:
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(value))
end

defmodule ScfHost.MCP.Tools do
  @moduledoc """
  The MCP tools over one signed SCF book. Reads are `ScfHost.Reports` views;
  writes build the same command params as the console and the JSON API and go
  through `ScfHost.Router.submit/3`. Results are plain JSON
  (`ScfHost.Reports.to_json/1`): ISO dates, integer centimes, string sides.
  """
  alias ScfHost.{I18n, Pieces, Reports, Router}

  @date %{type: "string", format: "date", description: "ISO date, YYYY-MM-DD"}
  @command_id %{
    type: "string",
    pattern: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$",
    description:
      "Your unique id for this operation. Retrying with the same id and content is safe (returns the original); a new operation needs a new id."
  }
  @piece %{
    type: "string",
    minLength: 1,
    maxLength: 128,
    description: "The pièce justificative's number or reference (invoice no., statement ref…)"
  }
  @sha %{
    type: "string",
    pattern: "^[0-9a-fA-F]{64}$",
    description: "SHA-256 (hex) returned by scf_upload_piece for the pièce's file"
  }
  @window %{
    du: Map.put(@date, :description, "From (ISO date)"),
    au: Map.put(@date, :description, "To (ISO date)")
  }

  def instructions,
    do: """
    Algerian SCF double-entry accounting (Loi 07-11) for one entity, on a signed, append-only ledger. Amounts are integer centimes of DZD (100 = 1 DA). Accounts are SCF chart numbers, classes 1–7, or sub-accounts of a listed account (41100012 under 411).
    Every write needs a pièce justificative: call scf_upload_piece with the file first, then pass its piece number and sha256. Entries are never edited or deleted: correct with scf_reverse_entry, then post the right entry. New writes must fall in the open exercice (scf_book). scf_close_year is irreversible.
    Write receipts identify the admitted event (event_sequence) and its standing at admission; sequence is the journal posting position, or null for a closure. Exact retries return the original receipt under current authority. Use scf_book for current standing.
    """

  defp tool(name, title, description, props, required, annotations) do
    %{
      name: name,
      title: title,
      description: description,
      inputSchema: %{
        type: "object",
        properties: props,
        required: required,
        additionalProperties: false
      },
      annotations: annotations
    }
  end

  @read %{readOnlyHint: true, openWorldHint: false}
  @write %{
    readOnlyHint: false,
    destructiveHint: false,
    idempotentHint: true,
    openWorldHint: false
  }

  def list,
    do: [
      tool(
        "scf_book",
        "Book standing",
        "The book's standing: entity, first and open exercice, closed-through date, the accountant's grant and session, every clôture with its procès-verbal, and the entity's invoices with their recognition.",
        %{},
        [],
        @read
      ),
      tool(
        "scf_journal",
        "Journal",
        "Journal entries in (date, log position) order with their lines, totals, kind (entry, recognition, reversal), reversal links both ways, recognized invoice and pièce. Every exercice unless filtered.",
        Map.merge(@window, %{
          journal: %{
            type: "string",
            pattern: "^[A-Za-z]{2,4}$",
            description: "Journal code, e.g. VE"
          }
        }),
        [],
        @read
      ),
      tool(
        "scf_grand_livre",
        "General ledger",
        "Grand livre of one account or prefix (411, or a class such as 4) over a window (default: the open exercice): balance brought forward, each line with its running balance (débit − crédit), totals and closing balance.",
        Map.merge(@window, %{
          compte: %{
            type: "string",
            pattern: "^[1-7][0-9]{0,7}$",
            description: "Account number or prefix"
          }
        }),
        ["compte"],
        @read
      ),
      tool(
        "scf_statements",
        "Financial statements",
        "For a window (default: the open exercice; or mois=YYYY-MM): balance générale, compte de résultat par nature, bilan at the window's end with the accounts behind each line, and the G50 TVA position.",
        Map.merge(@window, %{
          mois: %{type: "string", pattern: "^[0-9]{4}-[0-9]{2}$", description: "A month, YYYY-MM"}
        }),
        [],
        @read
      ),
      tool(
        "scf_chart_of_accounts",
        "Chart of accounts",
        "The SCF nomenclature (classes 1–7) with each account's balance in this book and whether it has moved.",
        %{},
        [],
        @read
      ),
      tool(
        "scf_tva_calc",
        "VAT calculator",
        "HT, TVA and TTC of an amount at the rate in force on a date (19 %/9 % since 2017, 17 %/7 % before). Posts nothing.",
        %{
          amount_minor: %{type: "integer", minimum: 0, description: "Amount in centimes"},
          base: %{
            type: "string",
            enum: ["ht", "ttc"],
            description: "Whether the amount is HT or TTC (default ht)"
          },
          taux: %{
            type: "string",
            enum: ["normal", "reduit"],
            description: "Rate class (default normal)"
          },
          date: @date
        },
        ["amount_minor", "date"],
        @read
      ),
      tool(
        "scf_upload_piece",
        "Upload a pièce justificative",
        "Keep a supporting document's bytes on this machine (8 MiB at most) and get its SHA-256, to cite in a write. Idempotent.",
        %{content_base64: %{type: "string", description: "The file's bytes, base64"}},
        ["content_base64"],
        %{readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false}
      ),
      tool(
        "scf_post_entry",
        "Post an écriture",
        "Sign and post a journal entry: Σ débit must equal Σ crédit, at least two lines, SCF accounts, dated in the open exercice, with its pièce.",
        %{
          command_id: @command_id,
          journal: %{
            type: "string",
            pattern: "^[A-Za-z]{2,4}$",
            description:
              "Journal code: AC achats, VE ventes, BQ banque, CA caisse, OD opérations diverses, or the entity's own"
          },
          date: @date,
          label: %{type: "string", maxLength: 256, description: "Libellé"},
          piece: @piece,
          document_sha256: @sha,
          lines: %{
            type: "array",
            minItems: 2,
            items: %{
              type: "object",
              properties: %{
                side: %{type: "string", enum: ["debit", "credit"]},
                account: %{type: "string", pattern: "^[1-7][0-9]{1,7}$"},
                amount_minor: %{type: "integer", minimum: 1, description: "Centimes"}
              },
              required: ["side", "account", "amount_minor"],
              additionalProperties: false
            }
          }
        },
        ~w(command_id journal date label piece document_sha256 lines),
        @write
      ),
      tool(
        "scf_reverse_entry",
        "Reverse an entry (contrepassation)",
        "Post the contrepassation of a journal entry (same lines, sides swapped), dated on or after it in the open exercice. An entry can be reversed once.",
        %{
          command_id: @command_id,
          sequence: %{
            type: "integer",
            minimum: 1,
            description: "The entry's log position (scf_journal 'sequence')"
          },
          date: @date,
          piece: @piece,
          document_sha256: @sha
        },
        ~w(command_id sequence date piece document_sha256),
        @write
      ),
      tool(
        "scf_recognize_invoice",
        "Recognize an invoice",
        "Post the revenue of an issued invoice (scf_book 'invoices'): full amount, no TVA, débit 411 / crédit 706, journal VE. Once per invoice.",
        %{
          command_id: @command_id,
          invoice_sequence: %{
            type: "integer",
            minimum: 1,
            description: "The invoice's log position"
          },
          date: @date,
          piece: @piece,
          document_sha256: @sha
        },
        ~w(command_id invoice_sequence date piece document_sha256),
        @write
      ),
      tool(
        "scf_close_year",
        "Close the open exercice",
        "IRREVERSIBLE: close the open exercice at 31 December; no entry dated in it is admitted afterwards and the next year opens. For a new closure, `year` must equal the open exercice. Exact retries use the original year and command ID. Requires the procès-verbal as pièce.",
        %{
          command_id: @command_id,
          year: %{type: "integer", description: "The exercice to close (original year on retry)"},
          piece: @piece,
          document_sha256: @sha
        },
        ~w(command_id year piece document_sha256),
        %{readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false}
      )
    ]

  @doc "Run tool `name` on `book` for the API session `ctx`."
  def call(name, args, ctx, book) do
    if Enum.any?(list(), &(&1.name == name)),
      do: run(name, args, ctx, book),
      else: {:error, :unknown_tool}
  end

  defp run("scf_book", _, _, book),
    do: ok(Map.put(Reports.status(book), :invoices, Reports.invoices(book)))

  defp run("scf_journal", a, _, book), do: ok(%{journal: Reports.journal(book, strings(a))})

  defp run("scf_grand_livre", a, _, book) do
    case Reports.grand_livre(book, strings(a)) do
      %{account: nil} -> {:error, {:invalid_arguments, "compte"}}
      g -> ok(g)
    end
  end

  defp run("scf_statements", a, _, book), do: ok(Reports.statements(book, strings(a)))

  defp run("scf_chart_of_accounts", _, _, book),
    do:
      ok(%{
        classes: for({class, rows} <- Reports.chart(book), do: %{class: class, accounts: rows})
      })

  defp run("scf_tva_calc", %{"amount_minor" => m} = a, _, _) when is_integer(m) and m >= 0 do
    params = Map.merge(strings(a), %{"montant" => ScfCore.Money.format(m, :fr)})

    case Reports.tva_calc(params) do
      {:ok, r} -> ok(r)
      {:error, reason} -> {:error, reason}
    end
  end

  defp run("scf_upload_piece", %{"content_base64" => b64}, _, _) when is_binary(b64) do
    with {:ok, bytes} <- Base.decode64(b64, ignore: :whitespace),
         hex = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower),
         {:ok, ^hex} <- Pieces.store(bytes, hex) do
      ok(%{sha256: hex, bytes: byte_size(bytes)})
    else
      :error -> {:error, :invalid_base64}
      {:error, :too_large} -> {:error, :document_too_large}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run("scf_post_entry", %{"lines" => lines} = a, ctx, book) when is_list(lines),
    do:
      write(
        ctx,
        book,
        Map.merge(take(a, ~w(command_id journal date label piece document_sha256)), %{
          "kind" => "entry",
          "lines" => lines
        })
      )

  defp run("scf_reverse_entry", %{"sequence" => seq} = a, ctx, book) when is_integer(seq),
    do:
      write(
        ctx,
        book,
        Map.merge(take(a, ~w(command_id date piece document_sha256)), %{
          "kind" => "reversal",
          "target" => seq
        })
      )

  defp run("scf_recognize_invoice", %{"invoice_sequence" => seq} = a, ctx, book)
       when is_integer(seq),
       do:
         write(
           ctx,
           book,
           Map.merge(take(a, ~w(command_id date piece document_sha256)), %{
             "kind" => "recognition",
             "invoice" => Integer.to_string(seq)
           })
         )

  defp run("scf_close_year", %{"year" => year} = a, ctx, book)
       when is_integer(year) and year in 1..9999 do
    # Never preempt the Log's duplicate check with mutable book standing.
    params =
      Map.merge(take(a, ~w(command_id piece document_sha256)), %{
        "kind" => "close",
        "through" => Date.to_iso8601(Date.new!(year, 12, 31))
      })

    case write(ctx, book, params) do
      {:error, :invalid_fiscal_close} ->
        # Preserve the MCP refusal code only after canonical refusal. This
        # read is for diagnostics, never for admission or receipt identity.
        with {:ok, current} <- CoopSubstrate.Scf.book(ctx, ScfHost.Auth.server()) do
          {:error, {:not_open_year, current.open_year}}
        end

      result ->
        result
    end
  end

  defp run(_, _, _, _), do: {:error, :invalid_arguments}

  defp write(ctx, book, params) do
    with {:ok, event} <- Router.submit_with_receipt(ctx, book, params) do
      receipt(event, book.first_year)
    end
  end

  # A receipt is historical, not a second observation of mutable standing.
  # SignedProjection admits a posting only in its open year, and every
  # closure advances exactly one year. first_year is immutable per book.
  defp receipt(event, first_year) do
    close? = event.type == "ScfFiscalYearClosedV1"
    date = Date.from_iso8601!(event.payload[if(close?, do: "through", else: "date")])
    open_year = if close?, do: date.year + 1, else: date.year

    closed_through =
      if open_year > first_year, do: Date.new!(open_year - 1, 12, 31), else: nil

    ok(%{
      status: "admitted",
      command_id: event.payload["command_id"],
      event_sequence: event.global_seq,
      sequence: if(close?, do: nil, else: event.global_seq),
      open_year: open_year,
      closed_through: closed_through
    })
  end

  defp take(a, keys), do: for(k <- keys, is_map_key(a, k), into: %{}, do: {k, a[k]})
  defp strings(a), do: for({k, v} <- a, is_binary(v), into: %{}, do: {k, v})
  defp ok(value), do: {:ok, Reports.to_json(value)}

  @doc "A refusal for the model: its code, then the English explanation."
  def explain({:not_open_year, year}),
    do: "not_open_year: the open exercice is #{year}; only it can be closed."

  def explain(:invalid_base64), do: "invalid_base64: content_base64 is not base64."

  def explain(reason) do
    code =
      case reason do
        r when is_atom(r) -> Atom.to_string(r)
        {r, _} when is_atom(r) -> Atom.to_string(r)
        {r, _, _} when is_atom(r) -> Atom.to_string(r)
        _ -> "refused"
      end

    "#{code}: #{I18n.message(:en, reason)}"
  end
end
