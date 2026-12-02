defmodule TaskHost.AssistantTest.Scripted do
  @moduledoc "Replies from a list held by the test process; records every request."
  @behaviour TaskHost.Assistant.Model

  @impl true
  def complete(request, %{script: agent}) do
    Agent.get_and_update(agent, fn %{replies: [reply | rest], requests: seen} ->
      {reply, %{replies: rest, requests: seen ++ [request]}}
    end)
  end

  def start(replies) do
    {:ok, agent} = Agent.start_link(fn -> %{replies: replies, requests: []} end)
    agent
  end

  def requests(agent), do: Agent.get(agent, & &1.requests)
end
