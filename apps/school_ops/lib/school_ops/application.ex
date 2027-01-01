defmodule SchoolOps.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children =
      case Application.get_env(:school_ops, :protected_assessment) do
        nil ->
          []

        opts ->
          [
            {SchoolOps.ProtectedAssessment,
             Keyword.put(opts, :name, SchoolOps.ProtectedAssessment)}
          ]
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: SchoolOps.Supervisor)
  end
end
