defmodule Mix.Tasks.Restaurant.Catalog do
  use Mix.Task

  @shortdoc "Put a signed catalog product with a granted catalog device key"

  @impl true
  def run(args), do: RestaurantHost.CatalogCommands.main(args)
end
