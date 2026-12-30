defmodule Mix.Tasks.Storefront.Verify do
  @shortdoc "Verifies a bought entitlement offline"
  @moduledoc """
  Checks an entitlement against the seller's published keys, reading only
  the two files; it opens no connection.

      mix storefront.verify ENTITLEMENT.json KEYS.json --holder NAME --lock LOCK

  Exits non-zero, naming the reason, unless the entitlement is the seller's
  genuine grant of that release lock to that holder.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {:ok, _} = Application.ensure_all_started(:crypto)

    case StorefrontHost.CLI.run(["verify" | args]) do
      {:ok, lines} -> Enum.each(lines, &Mix.shell().info(&1))
      {:error, message} -> Mix.raise(message)
    end
  end
end
