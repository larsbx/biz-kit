defmodule TaskHost.Assistant.Model do
  @moduledoc """
  The assistant's model port. A request and its reply use the Claude Messages
  API's JSON shape (string keys): `system`, `tools` and `messages` in, and
  `stop_reason` and `content` out. `TaskHost.Assistant.Claude` calls the API
  directly; another runtime, such as Hermes through AgentCore, implements
  this port by translating to and from that shape.
  """

  @type request :: %{optional(String.t()) => term}
  @type reply :: %{required(String.t()) => term}

  @callback complete(request, config :: map) :: {:ok, reply} | {:error, :model_unavailable}
end
