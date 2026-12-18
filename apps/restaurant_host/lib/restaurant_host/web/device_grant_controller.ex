defmodule RestaurantHost.Web.DeviceGrantController do
  @moduledoc """
  The host's side of `mix restaurant.grant` (`RestaurantHost.DeviceGrants`):
  show a device's grant, hold it for a governance key, admit the signature.
  Nothing here can sign: only a governance signature on exactly the held
  grant is admitted, by the ledger.
  """
  use Phoenix.Controller, formats: [:json]

  alias CoopSubstrate.Governance.{Authorization, Read}
  alias RestaurantHost.{CatalogCommands, DeviceGrants, Management, Refusal, Restaurant}

  require Logger

  def show(conn, %{"device" => device}) do
    case DeviceGrants.details(Restaurant.current(), device) do
      {:ok, d} -> json(conn, DeviceGrants.json(d))
      error -> refuse(conn, error)
    end
  end

  def prepare(conn, _params) do
    r = Restaurant.current()

    with %{"device" => device} <- conn.path_params,
         %{"governance_key_id" => key_id, "chapter_id" => chapter, "merchant_id" => merchant} =
           body <- conn.body_params,
         true <- map_size(body) == 3 and DeviceGrants.identifier?(key_id),
         true <- chapter == r.chapter and merchant == r.merchant,
         :ok <- authorize(conn, key_id, chapter),
         {:ok, held} <- DeviceGrants.prepare(r, device, key_id) do
      held_response(conn, held)
    else
      {:error, _} = error -> refuse(conn, error)
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  def menu(conn, _) do
    r = Restaurant.current() |> Restaurant.published_menu()
    json(conn, %{chapter_id: r.chapter, merchant_id: r.merchant, revision: r.menu_revision})
  end

  def prepare_management(conn, _) do
    r = Restaurant.current()

    with %{"operation" => operation} <- conn.path_params,
         %{"governance_key_id" => key_id, "chapter_id" => chapter, "payload" => payload} = body <-
           conn.body_params,
         true <- map_size(body) == 3 and DeviceGrants.identifier?(key_id) and is_map(payload),
         true <- chapter == r.chapter,
         :ok <- authorize(conn, key_id, chapter),
         {:ok, held} <- Management.prepare(r, operation, payload, key_id) do
      held_response(conn, held)
    else
      {:error, _} = error -> refuse(conn, error)
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  def submit_management(conn, _) do
    with %{"operation" => operation, "id" => id} <- conn.path_params,
         {:ok, signature} <- signature(conn.body_params),
         {:ok, env} <- Management.submit(Restaurant.current(), operation, id, signature) do
      admitted_response(conn, env)
    else
      {:error, _} = error -> refuse(conn, error)
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  # A catalog device prepares for itself: the request is signed by its own
  # granted key, as governance signs its preparation.
  def prepare_catalog(conn, _) do
    r = Restaurant.current()

    with %{"key_id" => key_id, "chapter_id" => chapter, "payload" => payload} = body <-
           conn.body_params,
         true <- map_size(body) == 3 and chapter == r.chapter,
         [header] <- get_req_header(conn, "authorization"),
         :ok <- CatalogCommands.authorize(r, key_id, header, conn.method, conn.request_path),
         {:ok, held} <- CatalogCommands.prepare(r, key_id, payload, conn.request_path) do
      held_response(conn, held)
    else
      {:error, _} = error -> refuse(conn, error)
      [] -> refuse(conn, {:error, :forbidden})
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  def submit_catalog(conn, _) do
    with %{"id" => id} <- conn.path_params,
         {:ok, signature} <- signature(conn.body_params),
         {:ok, env} <- CatalogCommands.submit(Restaurant.current(), id, signature) do
      admitted_response(conn, env)
    else
      {:error, _} = error -> refuse(conn, error)
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  def submit(conn, _params) do
    with %{"device" => device, "id" => id} <- conn.path_params,
         {:ok, signature} <- signature(conn.body_params),
         {:ok, env} <- DeviceGrants.submit(Restaurant.current(), device, id, signature) do
      admitted_response(conn, env)
    else
      {:error, _} = error -> refuse(conn, error)
      _ -> refuse(conn, {:error, :bad_request})
    end
  end

  defp signature(%{"signature" => sig} = body) when map_size(body) == 1 and is_binary(sig) do
    case Base.url_decode64(sig, padding: false) do
      {:ok, <<_::512>> = signature} -> {:ok, signature}
      _ -> {:error, :bad_request}
    end
  end

  defp signature(_), do: {:error, :bad_request}

  defp held_response(conn, held) do
    conn
    |> put_status(201)
    |> json(%{
      id: held.id,
      type: held.type,
      signing_bytes: Base.url_encode64(held.signing_bytes, padding: false),
      expires_at: held.expires_at
    })
  end

  defp admitted_response(conn, env),
    do: conn |> put_status(201) |> json(%{event_id: env.event_id, global_seq: env.global_seq})

  # Authenticate preparation as well as the final event. Otherwise anyone
  # knowing the public governance key ID could evict an operator's live holds.
  defp authorize(conn, key_id, chapter) do
    with [header] <- get_req_header(conn, "authorization"),
         {:ok, %{key_id: ^key_id} = request, signature} <-
           Authorization.parse(header, conn.method, conn.request_path),
         {:ok, chapters} <- Read.authorize(request, signature),
         true <- chapter in chapters do
      :ok
    else
      _ -> {:error, :forbidden}
    end
  end

  defp refuse(conn, {:error, :forbidden}),
    do: conn |> put_status(403) |> json(%{error: "forbidden"})

  defp refuse(conn, {:error, :unknown_device}),
    do: conn |> put_status(404) |> json(%{error: "unknown_device"})

  # A bare reason as before; a wrapped one is logged, and named only from
  # `RestaurantHost.Refusal`'s ledger table.
  defp refuse(conn, {:error, reason}) do
    unless is_atom(reason),
      do: Logger.info("restaurant command refused: #{inspect(reason, limit: 10)}")

    conn |> put_status(422) |> json(%{error: Refusal.code(reason)})
  end
end
