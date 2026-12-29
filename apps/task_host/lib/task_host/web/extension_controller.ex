defmodule TaskHost.Web.ExtensionController do
  @moduledoc """
  Which extension releases run for a tenant, and governance's decisions on them
  (docs/architecture/2026-12-23-extension-activation.md).

  GET  /api/v1/chapters/:chapter_id/tenants/:tenant_id/extensions
       -> {running, decided}: what this server runs, and every decision's outcome
  POST …/extensions/:extension_id/:action            enable | disable
       -> the command to sign, held as a batch of one
  POST …/extensions/:extension_id/:action/:held_id   {signatures}
       -> append it

  Listing and preparing need a request signed by a governance key of the chapter; the
  signature is what authorizes the rest. The server holds no key and signs nothing.
  """
  use Phoenix.Controller, formats: [:json]

  import TaskHost.Web.Requests

  alias CoopSubstrate.{Commands, Domains, Log}
  alias ProofBankCore.Activations

  def index(conn, %{"chapter_id" => chapter, "tenant_id" => tenant}) do
    with :ok <- governing(conn, chapter) do
      json(conn, %{
        running:
          for(
            {_slot, %{release: r, switched: on}} <- Domains.releases(),
            do: Map.put(r, :switched, on)
          ),
        decided: Map.values(decided(chapter, tenant))
      })
    end
  end

  def prepare(conn, %{"chapter_id" => chapter} = params) do
    with :ok <- governing(conn, chapter),
         {:ok, body} <- json_body(conn),
         {:ok, key_id} <- string(body["governance_key_id"]),
         {:ok, command} <- command(params),
         {:ok, signer} <- Commands.governance_signer(chapter, key_id),
         {:ok, held} <- Commands.hold_batch(owner(params), chapter, [command], signer) do
      held_batch(conn, held)
    else
      %Plug.Conn{} = refused -> refused
      error -> refuse(conn, error)
    end
  end

  def submit(conn, %{"held_id" => id} = params) do
    with {:ok, body} <- json_body(conn),
         {:ok, signatures} <- bytes(body["signatures"]),
         {:ok, envs} <- Commands.submit_batch(owner(params), id, signatures) do
      appended(conn, envs)
    else
      error -> refuse(conn, error)
    end
  end

  defp command(params) do
    %{"chapter_id" => chapter, "tenant_id" => tenant, "extension_id" => id, "action" => action} =
      params

    with {:ok, release} <- release(id, action, decided(chapter, tenant)) do
      case Activations.command(Log.gate().extensions, chapter, tenant, release, action) do
        # What the ledger would refuse, said before anyone signs.
        {:error, {_, _} = reason} -> {:error, {:invalid, reason}}
        result -> result
      end
    end
  end

  # What is enabled is what runs here. What was enabled can be disabled wherever it ran.
  defp release(id, "disable", decided) do
    case decided do
      %{^id => %{release: release}} -> {:ok, release}
      _ -> {:error, :unknown_extension}
    end
  end

  defp release(id, _action, _decided) do
    Enum.find_value(Domains.releases(), {:error, :unknown_extension}, fn {_slot, running} ->
      if running.release.id == id, do: {:ok, running.release}
    end)
  end

  defp decided(chapter, tenant), do: Activations.all(Log.gate().extensions, chapter, tenant)

  # Whoever submits must name the same request as whoever prepared.
  defp owner(params),
    do: {:extension, Map.take(params, ~w(chapter_id tenant_id extension_id action))}
end
