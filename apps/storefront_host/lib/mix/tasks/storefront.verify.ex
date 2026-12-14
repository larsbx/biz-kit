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
    with {opts, [entitlement, keys], []} <-
           OptionParser.parse(args, strict: [holder: :string, lock: :string]),
         {:ok, holder} <- Keyword.fetch(opts, :holder),
         {:ok, lock} <- Keyword.fetch(opts, :lock) do
      check(entitlement, keys, holder, lock)
    else
      _ ->
        Mix.raise(
          "usage: mix storefront.verify ENTITLEMENT.json KEYS.json --holder NAME --lock LOCK"
        )
    end
  end

  defp check(entitlement, keys, holder, lock) do
    {:ok, _} = Application.ensure_all_started(:crypto)

    case StorefrontHost.Verify.verify(File.read!(entitlement), File.read!(keys), holder, lock) do
      :ok -> Mix.shell().info("ok: a genuine entitlement of #{holder} to #{lock}")
      {:error, reason} -> Mix.raise("not verified: #{inspect(reason)}")
    end
  end
end
