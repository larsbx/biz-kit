defmodule RestaurantHost.ReleaseTasks do
  @moduledoc """
  Release tasks for the `restaurant` release, where Mix is absent
  (docs/deploy.md). An explicit operator step before each start, never run on
  boot:

      bin/restaurant eval "RestaurantHost.ReleaseTasks.migrate()"

  The host keeps no database of its own: every order lives in the ledger, so
  migrating means initializing the ledger's event stores. Idempotent.
  """

  @doc "Review and enroll devices from an operator's release copy, without starting the host."
  def grant(args), do: RestaurantHost.Enrollment.main(args)

  @doc "Publish a menu or revoke a device from an operator's release copy."
  def manage(args), do: RestaurantHost.Management.main(args)

  @doc "Put a catalog product with a granted catalog device key from an operator's release copy."
  def catalog(args), do: RestaurantHost.CatalogCommands.main(args)

  @doc """
  Sign a stock command or recipe (a granted `stock` device key), or a waste or
  count adjustment (a granted `stock_adjust` device key), from a release copy.
  """
  def stock(args), do: RestaurantHost.CatalogCommands.main(args)

  @spec migrate() :: :ok
  def migrate, do: CoopSubstrate.ReleaseTasks.init_event_stores()
end
