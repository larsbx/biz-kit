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
  @default_timeout 10_000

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
    timeout = Keyword.get(opts, :decrypt_timeout_ms, @default_timeout)
    limit = Keyword.get(opts, :max_decryptions, 4)

    with true <- is_function(admit, 3),
         true <- is_integer(timeout) and timeout in 1..60_000,
         true <- is_integer(limit) and limit > 0,
         {:ok, %{mode: mode, type: :directory}} <- File.stat(Path.dirname(path)),
         true <- Bitwise.band(mode, 0o077) == 0,
         {:ok, @table} <- :dets.open_file(@table, file: String.to_charlist(path)),
         :ok <- File.chmod(path, 0o600),
         :ok <- recover(),
         {:ok, workers} <- Task.Supervisor.start_link(max_children: limit) do
      {:ok,
       %{admit: admit, gate: gate, forms: forms, live: %{}, workers: workers, timeout: timeout}}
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

  def handle_call({:start, session, id, attempt_id}, {pid, _} = from, state) do
    with true <- node(pid) == node() or {:error, :forbidden},
         {:ok, record} <- learner_record(id, session),
         :ok <- may_start(record.current, attempt_id, now()),
         {:ok, form} <- assigned_form(state, record) do
      start_sitting(state, record, form, session, from)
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
    case state.live[id] do
      %{pid: ^pid, attempt: ^attempt_id} = live ->
        {:ok, record} = lookup(id)
        reason = elapsed(record.current, live) || :disconnected
        {:reply, :ok, close(state, record, reason)}

      _ ->
        {:reply, {:error, :closed}, state}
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
  def handle_info({:grant, id, attempt, ref, result}, state) do
    case state.live[id] do
      %{attempt: ^attempt, job: %{ref: ^ref}} = live ->
        {:ok, record} = lookup(id)
        {:noreply, finish_start(state, record, live, result)}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    match =
      Enum.find(state.live, fn {_, live} ->
        live.monitor == ref or match?(%{ref: ^ref}, live.job)
      end)

    case match do
      {id, live} ->
        {:ok, record} = lookup(id)
        reason = if live.monitor == ref, do: :disconnected, else: :unavailable
        {:noreply, close(state, record, elapsed(record.current, live) || reason)}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info({:deadline, id, attempt, token}, state) do
    case state.live[id] do
      %{attempt: ^attempt, token: ^token} ->
        {_, state} = expire(state, id, attempt)
        {:noreply, state}

      _ ->
        {:noreply, state}
    end
  end

  @impl true
  def terminate(_reason, _state), do: :dets.close(@table)

  # Reserve capacity before consuming an attempt. The temporary child cannot
  # invoke TclMesh until this server sends the post-sync message.
  defp start_sitting(state, record, form, session, {pid, _} = from) do
    case Task.Supervisor.start_child(state.workers, &await_grant/0) do
      {:ok, worker} ->
        id = record.id
        attempt = record.current
        ref = Process.monitor(worker)
        monitor = Process.monitor(pid)
        started = monotonic_ms()
        offset = started - now_ms()
        latest = offset + attempt.latest_start * 1000
        cutoff = min(latest, started + state.timeout)
        job = %{pid: worker, ref: ref, from: from, latest: latest, cutoff: cutoff}

        live = %{
          pid: pid,
          monitor: monitor,
          session: session,
          attempt: attempt.id,
          deadline: offset + attempt.ends_at * 1000,
          job: job,
          token: ref,
          timer: schedule(id, attempt.id, ref, cutoff)
        }

        persist(put_in(record.current.status, :active))
        grant = %{id: attempt.id, holder: record.learner, expires_at: attempt.latest_start}
        send(worker, {:open, self(), ref, id, state.gate, grant, form, cutoff})
        {:noreply, put_in(state.live[id], live)}

      {:error, _} ->
        {:reply, {:error, :unavailable}, state}
    end
  end

  defp await_grant do
    receive do
      {:open, server, ref, id, gate, grant, form, cutoff} ->
        result = AssessmentGrant.open(gate, grant, form, cutoff - monotonic_ms())
        send(server, {:grant, id, grant.id, ref, result})
    end
  end

  defp finish_start(state, record, live, result) do
    attempt = record.current
    valid = principal(live.session) == {:ok, record.learner} and Process.alive?(live.pid)

    cond do
      reason = elapsed(attempt, live) ->
        close(state, record, reason)

      not valid ->
        close(state, record, :disconnected)

      result == {:error, :expired} ->
        close(state, record, :expired)

      true ->
        case result do
          {:ok, questions} when is_binary(questions) ->
            cancel(live)
            timer = schedule(record.id, attempt.id, :active, live.deadline)
            payload = %{questions: questions, ends_at: attempt.ends_at}
            GenServer.reply(live.job.from, {:ok, payload})
            put_in(state.live[record.id], %{live | job: nil, timer: timer, token: :active})

          _ ->
            close(state, record, :unavailable)
        end
    end
  end

  defp schedule(id, attempt, token, deadline) do
    Process.send_after(self(), {:deadline, id, attempt, token}, deadline, abs: true)
  end

  defp elapsed(attempt, live) do
    time = monotonic_ms()
    wall = now()

    cond do
      wall >= attempt.ends_at or time >= live.deadline -> :expired
      live.job && (wall >= attempt.latest_start or time >= live.job.latest) -> :expired
      live.job && time >= live.job.cutoff -> :unavailable
      true -> nil
    end
  end

  defp cancel(live) do
    Process.cancel_timer(live.timer, async: true, info: false)

    if live.job do
      Process.demonitor(live.job.ref, [:flush])
      Process.exit(live.job.pid, :kill)
    end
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

    reason =
      cond do
        attempt.id != attempt_id -> nil
        attempt.status == :assigned and attempt.latest_start <= now() -> :expired
        attempt.status == :active -> elapsed(attempt, state.live[id])
        true -> nil
      end

    if reason do
      {put_in(record.current.status, reason), close(state, record, reason)}
    else
      {record, state}
    end
  end

  defp live(state, id, attempt, pid) do
    case {state.live[id], lookup(id)} do
      {%{pid: ^pid, job: nil} = live, {:ok, %{current: %{id: ^attempt, status: :active}}}} ->
        {:ok, live}

      _ ->
        {:error, :closed}
    end
  end

  defp close(state, record, status) do
    persist(put_in(record.current.status, status))

    case Map.pop(state.live, record.id) do
      {nil, _} ->
        state

      {live, rest} ->
        cancel(live)
        Process.demonitor(live.monitor, [:flush])

        if live.job do
          GenServer.reply(live.job.from, {:error, status})
        else
          send(live.pid, {:protected_assessment_closed, record.id, record.current.id, status})
        end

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
  defp monotonic_ms, do: System.monotonic_time(:millisecond)
  defp now_ms, do: System.system_time(:millisecond)
end
