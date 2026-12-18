defmodule Mix.Tasks.Restaurant.Stock do
  use Mix.Task

  @shortdoc "Sign a stock command or recipe with a granted stock device key"

  @impl true
  def run(args), do: RestaurantHost.CatalogCommands.main(args)
end
