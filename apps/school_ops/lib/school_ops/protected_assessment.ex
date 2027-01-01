defmodule SchoolOps.ProtectedAssessment do
  @moduledoc """
  Single-host runtime for private, one-sitting assessments.

  The host supplies its scoped admission function, a reviewed form catalog,
  a private storage path and the TclMesh adapter configuration. Only the
  authenticated transport process that opens an attempt can write to it.
  Its exit closes the attempt. Startup closes every interrupted sitting
  before accepting a request.
  """
  use GenServer

  alias BizKit.Identity
  alias BizKit.Identity.Principal
  alias SchoolOps.AssessmentGrant

  @table __MODULE__
  @max_answers 64_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def assign(server, session, learner, form, window),
    do: GenServer.call(server, {:assign, session, learner, form, window})

  def start(server, session, assignment, attempt),
    do: GenServer.call(server, {:start, session, assignment, attempt}, :infinity)

  def status(server, session, assignment),
    do: GenServer.call(server, {:status, session, assignment})

  def save(server, assignment, attempt, answers),
    do: GenServer.call(server, {:write, assignment, attempt, answers, :active})

  def submit(server, assignment, attempt, answers),
    do: GenServer.call(server, {:write, assignment, attempt, answers, :submitted})

  def disconnect(server, assignment, attempt),
    do: GenServer.call(server, {:disconnect, assignment, attempt})

  def review(server, session, assignment, attempt),
    do: GenServer.call(server, {:review, session, assignment, attempt})

  def retest(server, session, assignment, previous, form, window),
    do: GenServer.call(server, {:retest, session, assignment, previous, form, window})

  @impl true
  def init(opts) do
    path = opts |> Keyword.fetch!(:private_store) |> Path.expand()
    forms = Keyword.fetch!(opts, :forms)
    admit = Keyword.fetch!(opts, :admit)
    gate = Keyword.fetch!(opts, :tclmesh)

    with true <- is_function(admit, 3),
         {:ok, %{mode: mode, type: :directory}} <- File.stat(Path.dirname(path)),
         true <- Bitwise.band(mode, 0o077) == 0,
         {:ok, @table} <- :dets.open_file(@table, file: String.to_charlist(path)),
         :ok <- File.chmod(path, 0o600),
         :ok <- recover() do
      {:ok, %{admit: admit, gate: gate, forms: forms, live: %{}}}
    else
      _ -> {:stop, :private_assessment_store_unavailable}
    end
  end

  @impl true
  def handle_call({:assign, session, learner, form_id, window}, _from, state) do
    result =
      with true <- Principal.valid?(learner) or {:error, :invalid_learner},
           {:ok, form} <- form(state, form_id),
           :ok <- validate_window(window),
           {:ok, approval} <- admit(state, session, :assign, form.scope, learner),
           assignment = assignment_id(form.scope, learner),
           {:error, :unknown_assignment} <- lookup(assignment) do
        attempt = attempt(form_id, form, window, approval)

        persist(%{
          id: assignment,
          scope: form.scope,
          learner: learner,
          current: attempt,
          history: []
        })

        {:ok, %{assignment: assignment, attempt: attempt.id}}
      else
        {:ok, _existing} -> {:error, :already_assigned}
        {:error, _} = error -> error
      end

    {:reply, result, state}
  end

  def handle_call({:start, session, id, attempt_id}, {pid, _}, state) do
    with true <- node(pid) == node() or {:error, :forbidden},
         {:ok, record} <- learner_record(id, session),
         :ok <- may_start(record.current, attempt_id, now()),
         {:ok, form} <- assigned_form(state, record) do
      start_sitting(state, record, form, session, pid)
    else
      {:error, :expired} = error ->
        {_, state} = expire(state, id, attempt_id)
        {:reply, error, state}

      {:error, _} = error ->
        {:reply, error, state}
    end
  end

  def handle_call({:status, session, id}, _from, state) do
    with {:ok, record} <- learner_record(id, session) do
      {record, state} = expire(state, id, record.current.id)

      {:reply,
       {:ok, Map.take(record.current, [:id, :status, :opens_at, :latest_start, :ends_at])}, state}
    else
      {:error, _} = error -> {:reply, error, state}
    end
  end

  def handle_call({:write, id, attempt_id, answers, status}, {pid, _}, state) do
    with true <-
           (is_binary(answers) and byte_size(answers) <= @max_answers) or
             {:error, :invalid_answers},
         {:ok, live} <- live(state, id, attempt_id, pid) do
      {record, state} = expire(state, id, attempt_id)

      case {record.current.status, principal(live.session), Process.alive?(pid)} do
        {:active, {:ok, learner}, true} when learner == record.learner ->
          record = put_in(record.current.answers, answers)

          if status == :submitted do
            {:reply, :ok, close(state, record, :submitted)}
          else
            persist(record)
            {:reply, :ok, state}
          end

        {:active, _, _} ->
          {:reply, {:error, :closed}, close(state, record, :disconnected)}

        _ ->
          {:reply, {:error, :closed}, state}
      end
    else
      {:error, _} = error -> {:reply, error, state}
    end
  end

  def handle_call({:disconnect, id, attempt_id}, {pid, _}, state) do
    case live(state, id, attempt_id, pid) do
      {:ok, _live} ->
        {:ok, record} = lookup(id)
        {:reply, :ok, close(state, record, :disconnected)}

      {:error, _} = error ->
        {:reply, error, state}
    end
  end

  def handle_call({:review, session, id, attempt_id}, _from, state) do
    result =
      with {:ok, record} <- lookup(id),
           {:ok, _approval} <- admit(state, session, :review, record.scope, record.learner),
           %{} = result <- Enum.find([record.current | record.history], &(&1.id == attempt_id)) do
        {:ok, Map.take(result, [:id, :status, :form, :answers, :approval])}
      else
        nil -> {:error, :unknown_attempt}
        {:error, _} = error -> error
      end

    {:reply, result, state}
  end

  def handle_call({:retest, session, id, previous, form_id, window}, _from, state) do
    with {:ok, record} <- lookup(id),
         {:ok, approval} <- admit(state, session, :retest, record.scope, record.learner),
         :ok <- validate_window(window),
         {:ok, %{scope: scope} = form} when scope == record.scope <- form(state, form_id) do
      {record, state} = expire(state, id, previous)

      result =
        with :ok <- replaces(record.current, previous),
             false <- Enum.any?([record.current | record.history], &(&1.digest == form.digest)) do
          fresh = attempt(form_id, form, window, approval)
          persist(%{record | current: fresh, history: [record.current | record.history]})
          {:ok, %{assignment: id, attempt: fresh.id}}
        else
          true -> {:error, :form_already_used}
          {:error, _} = error -> error
        end

      {:reply, result, state}
    else
      {:ok, _form} -> {:reply, {:error, :wrong_assessment}, state}
      {:error, _} = error -> {:reply, error, state}
    end
  end

  @impl true
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    case Enum.find(state.live, fn {_id, live} -> live.monitor == monitor end) do
      {id, _live} ->
        {:ok, record} = lookup(id)
        {:noreply, close(state, record, :disconnected)}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info({:deadline, id, attempt}, state) do
    case lookup(id) do
      {:ok, %{current: %{id: ^attempt, status: :active}} = record} ->
        {:noreply, close(state, record, :expired)}

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def terminate(_reason, _state), do: :dets.close(@table)

  defp start_sitting(state, record, form, session, pid) do
    id = record.id
    attempt = record.current
    monitor = Process.monitor(pid)
    deadline = System.monotonic_time(:millisecond) + max(attempt.ends_at * 1000 - now_ms(), 0)

    # Commit the one-way transition before TclMesh can release any question.
    # A host or connection crash at any later point can never restart this form.
    record = put_in(record.current.status, :active)
    persist(record)

    grant = %{id: attempt.id, holder: record.learner, expires_at: attempt.latest_start}

    case AssessmentGrant.open(state.gate, grant, form) do
      {:ok, questions} ->
        cond do
          now() >= attempt.latest_start or System.monotonic_time(:millisecond) >= deadline ->
            refused_start(state, record, monitor, :expired)

          not Process.alive?(pid) or principal(session) != {:ok, record.learner} ->
            refused_start(state, record, monitor, :disconnected)

          true ->
            timer = Process.send_after(self(), {:deadline, id, attempt.id}, deadline, abs: true)

            live = %{
              pid: pid,
              monitor: monitor,
              timer: timer,
              session: session,
              deadline: deadline
            }

            {:reply, {:ok, %{questions: questions, ends_at: attempt.ends_at}},
             put_in(state.live[id], live)}
        end

      {:error, reason} ->
        refused_start(state, record, monitor, reason)
    end
  end

  defp refused_start(state, record, monitor, reason) do
    Process.demonitor(monitor, [:flush])
    terminal = if reason in [:expired, :disconnected], do: reason, else: :unavailable
    {:reply, {:error, terminal}, close(state, record, terminal)}
  end

  defp validate_window(%{opens_at: start, latest_start: latest, ends_at: ending})
       when is_integer(start) and is_integer(latest) and is_integer(ending) and
              start > 0 and start < latest and latest <= ending do
    if now() < latest, do: :ok, else: {:error, :expired}
  end

  defp validate_window(_window), do: {:error, :invalid_window}

  defp may_start(%{id: id, status: :assigned} = attempt, id, now) do
    cond do
      now < attempt.opens_at -> {:error, :not_open}
      now >= attempt.latest_start -> {:error, :expired}
      true -> :ok
    end
  end

  defp may_start(_, _, _), do: {:error, :closed}

  defp replaces(%{id: id, status: status}, id) when status not in [:assigned, :active], do: :ok
  defp replaces(_, _), do: {:error, :attempt_not_replaceable}

  defp expire(state, id, attempt_id) do
    {:ok, record} = lookup(id)
    attempt = record.current
    now = now()
    live = state.live[id]

    cond do
      attempt.id == attempt_id and attempt.status == :assigned and attempt.latest_start <= now ->
        {put_in(record.current.status, :expired), close(state, record, :expired)}

      attempt.id == attempt_id and attempt.status == :active and
          (attempt.ends_at <= now or live.deadline <= System.monotonic_time(:millisecond)) ->
        {put_in(record.current.status, :expired), close(state, record, :expired)}

      true ->
        {record, state}
    end
  end

  defp live(state, id, attempt, pid) do
    case {state.live[id], lookup(id)} do
      {%{pid: ^pid} = live, {:ok, %{current: %{id: ^attempt, status: :active}}}} -> {:ok, live}
      _ -> {:error, :closed}
    end
  end

  defp close(state, record, status) do
    persist(put_in(record.current.status, status))

    case Map.pop(state.live, record.id) do
      {nil, _} ->
        state

      {live, rest} ->
        Process.cancel_timer(live.timer)
        Process.demonitor(live.monitor, [:flush])
        send(live.pid, {:protected_assessment_closed, record.id, record.current.id, status})
        %{state | live: rest}
    end
  end

  defp recover do
    :dets.foldl(
      fn
        {id, %{current: %{status: :active}}}, ids -> [id | ids]
        _, ids -> ids
      end,
      [],
      @table
    )
    |> Enum.each(fn id ->
      {:ok, record} = lookup(id)
      persist(put_in(record.current.status, :disconnected))
    end)
  end

  defp persist(record) do
    :ok = :dets.insert(@table, {record.id, record})
    :ok = :dets.sync(@table)
  end

  defp lookup(id) do
    case :dets.lookup(@table, id) do
      [{^id, record}] -> {:ok, record}
      [] -> {:error, :unknown_assignment}
    end
  end

  defp learner_record(id, session) do
    with {:ok, learner} <- principal(session),
         {:ok, %{learner: ^learner} = record} <- lookup(id) do
      {:ok, record}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp admit(state, session, action, scope, learner) do
    with {:ok, actor} <- principal(session),
         false <- actor == learner,
         {:ok, receipt} when is_binary(receipt) and byte_size(receipt) > 0 <-
           state.admit.(actor, action, %{scope: scope, learner: learner}) do
      {:ok, %{actor: actor, receipt: receipt}}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp principal(session) do
    case Identity.session_from_reference(session) do
      {:ok, %{principal: principal}} -> {:ok, principal}
      _ -> {:error, :forbidden}
    end
  end

  defp assigned_form(state, record) do
    with {:ok, form} <- form(state, record.current.form),
         true <- form.scope == record.scope and form.digest == record.current.digest do
      {:ok, form}
    else
      _ -> {:error, :assignment_form_changed}
    end
  end

  defp form(state, id) do
    case Map.fetch(state.forms, id) do
      {:ok, form} -> {:ok, form}
      :error -> {:error, :unknown_form}
    end
  end

  defp attempt(form_id, form, window, approval) do
    window
    |> Map.take([:opens_at, :latest_start, :ends_at])
    |> Map.merge(%{
      id: id(),
      status: :assigned,
      form: form_id,
      digest: form.digest,
      answers: "",
      approval: approval
    })
  end

  # Bind the admission slot to the learner and assessment scope. A second
  # initial assignment must never bypass the retest's form-history check.
  defp assignment_id(scope, learner) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary({scope, learner}, [:deterministic]))
    |> Base.encode16(case: :lower)
  end

  defp id, do: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
  defp now, do: System.system_time(:second)
  defp now_ms, do: System.system_time(:millisecond)
end
