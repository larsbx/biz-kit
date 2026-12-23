defmodule TaskHost.Web.SpecificationController do
  @moduledoc """
  A tenant's written specifications and governance's decisions on them
  (docs/architecture/2026-12-23-specification-approvals.md).

  GET  /api/v1/chapters/:chapter_id/tenants/:tenant_id/specifications
       -> every text ever proposed, with its status
  POST …/specifications                  {document}
  POST …/specifications/:digest/:action  approve | reject | revoke
       -> the commands to sign, held as one batch
  POST …/<either>/:held_id               {signatures}
       -> append them, all or none

  Listing and preparing need a request signed by a governance key of the chapter; the
  signatures are what authorizes the rest. The server holds no key and signs nothing.
  """
  use Phoenix.Controller, formats: [:json]

  import TaskHost.Web.Requests

  alias CoopSubstrate.{Commands, Log}
  alias ProofBankCore.{Approvals, DomainSpec}

  def index(conn, %{"chapter_id" => chapter, "tenant_id" => tenant}) do
    with :ok <- governing(conn, chapter) do
      texts = Approvals.texts(Log.gate().specifications, chapter, tenant)
      json(conn, for({digest, record} <- Enum.sort(texts), do: Map.put(record, :digest, digest)))
    end
  end

  def prepare(conn, %{"chapter_id" => chapter} = params) do
    with :ok <- governing(conn, chapter),
         {:ok, body} <- json_body(conn),
         {:ok, key_id} <- string(body["governance_key_id"]),
         {:ok, commands} <- commands(params, body),
         {:ok, signer} <- Commands.governance_signer(chapter, key_id),
         {:ok, held} <- Commands.hold_batch(owner(params), chapter, commands, signer) do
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

  defp commands(%{"digest" => digest, "action" => action} = params, _body) do
    %{"chapter_id" => chapter, "tenant_id" => tenant} = params

    case Approvals.commands(Log.gate().specifications, chapter, tenant, digest, action) do
      # What the ledger would refuse, said before anyone signs.
      {:error, {:specification_is, _} = reason} -> {:error, {:invalid, reason}}
      result -> result
    end
  end

  defp commands(%{"tenant_id" => tenant}, body) do
    with {:ok, document} <- string(body["document"]) do
      case DomainSpec.parse(document) do
        {:ok, spec} -> {:ok, [Approvals.propose(tenant, spec)]}
        {:error, _} -> {:error, :malformed_specification}
      end
    end
  end

  # Whoever submits must name the same request as whoever prepared.
  defp owner(params),
    do: {:specification, Map.take(params, ~w(chapter_id tenant_id digest action))}
end
