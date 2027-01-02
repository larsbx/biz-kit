defmodule SchoolOps.AssessmentSocket do
  @moduledoc """
  WebSocket transport for one protected sitting. Mount after the host has
  authenticated the application session. The configured origin is matched
  before upgrade. Each upgrade is a new transport, never a resumed sitting.
  """
  @behaviour WebSock

  alias SchoolOps.ProtectedAssessment

  @heartbeat_ms 5_000

  def upgrade(conn, server, session, assignment, attempt, origin) when is_binary(origin) do
    if Plug.Conn.get_req_header(conn, "origin") == [origin] do
      conn
      |> Plug.Conn.put_resp_header("cache-control", "no-store")
      |> WebSockAdapter.upgrade(
        __MODULE__,
        %{server: server, session: session, assignment: assignment, attempt: attempt},
        compress: false,
        max_frame_size: 65_536,
        timeout: 15_000
      )
    else
      Plug.Conn.send_resp(conn, 403, "")
    end
  rescue
    WebSockAdapter.UpgradeError -> Plug.Conn.send_resp(conn, 400, "")
  end

  @impl true
  def init(state) do
    with server when is_pid(server) <- GenServer.whereis(state.server),
         {:ok, %{questions: questions, ends_at: ends_at}} <-
           ProtectedAssessment.start(server, state.session, state.assignment, state.attempt) do
      state = %{state | server: server}
      monitor = Process.monitor(server)
      tick()
      state = Map.merge(state, %{ping: nil, monitor: monitor})

      {:push, frame(%{type: "started", questions: questions, ends_at: ends_at}), state}
    else
      {:error, reason} -> {:stop, :normal, 1008, frame(%{type: "refused", reason: reason}), state}
      nil -> {:stop, :normal, 1011, frame(%{type: "refused", reason: :unavailable}), state}
    end
  catch
    :exit, _reason ->
      {:stop, :normal, 1011, frame(%{type: "refused", reason: :unavailable}), state}
  end

  @impl true
  def handle_in({message, [opcode: :text]}, state) do
    with {:ok, %{"action" => action, "answers" => answers}} when action in ["save", "submit"] <-
           Jason.decode(message),
         :ok <- write(action, state, answers) do
      if action == "submit",
        do: {:stop, :normal, 1000, frame(%{type: "submitted"}), state},
        else: {:push, frame(%{type: "saved"}), state}
    else
      {:error, :closed} -> {:stop, :normal, 1008, frame(%{type: "closed"}), state}
      _ -> {:push, frame(%{type: "invalid_request"}), state}
    end
  end

  def handle_in(_frame, state), do: {:stop, :normal, 1003, state}

  defp write("save", state, answers),
    do: ProtectedAssessment.save(state.server, state.assignment, state.attempt, answers)

  defp write("submit", state, answers),
    do: ProtectedAssessment.submit(state.server, state.assignment, state.attempt, answers)

  @impl true
  def handle_info(:assessment_heartbeat, %{ping: nil} = state) do
    ping = :crypto.strong_rand_bytes(16)
    tick()
    {:push, {:ping, ping}, %{state | ping: ping}}
  end

  def handle_info(:assessment_heartbeat, state), do: {:stop, :normal, 1008, state}

  def handle_info(
        {:protected_assessment_closed, assignment, attempt, status},
        %{assignment: assignment, attempt: attempt} = state
      ),
      do: {:stop, :normal, 1000, frame(%{type: "closed", reason: status}), state}

  def handle_info({:DOWN, monitor, :process, _pid, _reason}, %{monitor: monitor} = state),
    do: {:stop, :normal, 1011, frame(%{type: "closed", reason: :disconnected}), state}

  def handle_info(_message, state), do: {:ok, state}

  @impl true
  def handle_control({ping, [opcode: :pong]}, %{ping: ping} = state),
    do: {:ok, %{state | ping: nil}}

  def handle_control(_frame, state), do: {:ok, state}

  @impl true
  def terminate(_reason, %{ping: _} = state) do
    ProtectedAssessment.disconnect(state.server, state.assignment, state.attempt)
    :ok
  catch
    :exit, _reason -> :ok
  end

  def terminate(_reason, _state), do: :ok

  defp frame(payload), do: {:text, Jason.encode!(payload)}
  defp tick(), do: Process.send_after(self(), :assessment_heartbeat, @heartbeat_ms)
end
