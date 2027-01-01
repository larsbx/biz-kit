defmodule TaskCore.Experiments do
  @moduledoc """
  Versioned experiment plans and business observations on ordinary tasks.

  An operator records a new plan to classify a task or adapt its hypotheses,
  measurements, objective, or constraints. An observation names the exact
  plan revision it used and includes the measured inputs and outputs. The
  comparison ranks feasible observations within each revision. Task workflow,
  readiness, and Definition of Done continue to use their own rules.
  """

  alias TaskCore.{Admission, State}

  @defined "TaskExperimentDefinedV1"
  @observed "TaskExperimentObservedV1"
  @subject %{
    "tenant_id" => :string,
    "project_id" => :string,
    "task_id" => :string,
    "principal_id" => :string,
    "authorization_event_id" => :string
  }
  @definition ~w(hypotheses inputs outputs objective constraints)
  @max_integer 9_007_199_254_740_991
  @empty %{revision: 0, revisions: %{}}

  def event_types do
    %{
      @defined =>
        spec(%{"expected_experiment_revision" => :int, "definition" => :any, "reason" => :string}),
      @observed =>
        spec(%{"experiment_revision" => :int, "observation_id" => :string, "observation" => :any})
    }
  end

  defp spec(fields) do
    %{
      required_roles: ["operator"],
      disclosure_class: :edges,
      stream: {:payload_fields, "tasks", ~w(tenant_id project_id task_id)},
      payload: %{required: Map.merge(@subject, fields), optional: %{}}
    }
  end

  @doc "Validate a plan from a signed command or a workflow blueprint."
  def validate_definition(definition) when is_map(definition) do
    hypotheses = definition["hypotheses"]
    inputs = definition["inputs"]
    outputs = definition["outputs"]

    if exact_fields?(definition, @definition) and
         is_list(hypotheses) and length(hypotheses) in 1..8 and
         Enum.all?(hypotheses, &text?(&1, 1000)) and
         metrics?(inputs, 0) and metrics?(outputs, 1) and
         objective?(definition["objective"], outputs) and
         constraints?(definition["constraints"], definition) do
      :ok
    else
      {:error, :invalid_experiment_definition}
    end
  end

  def validate_definition(_), do: {:error, :invalid_experiment_definition}

  defp metrics?(units, minimum)
       when is_map(units) and map_size(units) >= minimum and map_size(units) <= 16,
       do: Enum.all?(units, fn {id, unit} -> Admission.segment?(id) and text?(unit, 80) end)

  defp metrics?(_, _), do: false

  defp objective?(%{"metric" => metric, "direction" => direction} = objective, outputs),
    do:
      map_size(objective) == 2 and direction in ~w(minimize maximize) and
        Map.has_key?(outputs, metric)

  defp objective?(_, _), do: false

  defp constraints?(constraints, definition)
       when is_map(constraints) and map_size(constraints) <= 16 do
    Enum.all?(constraints, fn {id, constraint} ->
      Admission.segment?(id) and constraint?(constraint, definition)
    end)
  end

  defp constraints?(_, _), do: false

  defp constraint?(
         %{"on" => group, "metric" => metric, "op" => op, "limit" => limit} = c,
         definition
       ),
       do:
         map_size(c) == 4 and group in ~w(inputs outputs) and
           Map.has_key?(definition[group], metric) and
           op in ~w(at_most at_least) and measurement?(limit)

  defp constraint?(_, _), do: false

  defp valid_observation?(%{} = observation, definition) do
    time = observation["observed_at_ms"]

    exact_fields?(Map.delete(observation, "context"), ~w(observed_at_ms source inputs outputs)) and
      is_integer(time) and time in 0..@max_integer and text?(observation["source"], 512) and
      (not Map.has_key?(observation, "context") or text?(observation["context"], 1000)) and
      measurements?(observation["inputs"], definition["inputs"]) and
      measurements?(observation["outputs"], definition["outputs"])
  end

  defp valid_observation?(_, _), do: false

  defp measurements?(values, units) when is_map(values),
    do: exact_fields?(values, Map.keys(units)) and Enum.all?(Map.values(values), &measurement?/1)

  defp measurements?(_, _), do: false

  defp exact_fields?(map, fields),
    do: map_size(map) == length(fields) and Enum.all?(fields, &Map.has_key?(map, &1))

  defp text?(value, limit),
    do:
      is_binary(value) and byte_size(value) in 1..limit and String.valid?(value) and
        String.trim(value) != ""

  defp measurement?(value), do: is_integer(value) and value in -@max_integer..@max_integer

  def check(%{payload: p} = env, state) do
    with %{} = grant <- state.grants[p["authorization_event_id"]] || {:error, :unknown_task_grant},
         :ok <- Admission.authorized(env, grant),
         %{} = task <- state.tasks[State.task_key(env)] || {:error, :unknown_task} do
      check_command(env.type, task, experiment(task), p)
    end
  end

  defp check_command(@defined, task, experiment, p) do
    expected = p["expected_experiment_revision"]

    cond do
      task.state in ~w(completed cancelled) ->
        {:error, :task_finished}

      expected !== experiment.revision ->
        {:error, {:stale_experiment_revision, expected, experiment.revision}}

      not text?(p["reason"], 1000) ->
        {:error, :invalid_experiment_reason}

      true ->
        validate_definition(p["definition"])
    end
  end

  defp check_command(@observed, task, experiment, p) do
    id = p["observation_id"]
    revision = experiment.revisions[p["experiment_revision"]]

    cond do
      task.state == "cancelled" ->
        {:error, :task_finished}

      is_nil(revision) ->
        {:error, :unknown_experiment_revision}

      not Admission.segment?(id) ->
        {:error, :invalid_experiment_observation_id}

      Map.has_key?(revision.observations, id) ->
        {:error, :experiment_observation_exists}

      not valid_observation?(p["observation"], revision.definition) ->
        {:error, :invalid_experiment_observation}

      true ->
        :ok
    end
  end

  def handle_event(%{type: @defined, payload: p} = env, state) do
    update_in(state, [:tasks, State.task_key(env)], fn task ->
      define(task, env, p["definition"], p["reason"])
    end)
  end

  def handle_event(%{type: @observed, payload: p} = env, state) do
    observation = %{
      event_id: env.event_id,
      principal_id: p["principal_id"],
      data: p["observation"]
    }

    put_in(
      state,
      [
        :tasks,
        State.task_key(env),
        :experiment,
        :revisions,
        p["experiment_revision"],
        :observations,
        Access.key(p["observation_id"])
      ],
      observation
    )
  end

  def handle_event(_env, state), do: state

  @doc false
  def define(task, _env, nil, _reason), do: task

  def define(task, env, definition, reason) do
    experiment = experiment(task)
    number = experiment.revision + 1

    revision = %{
      event_id: env.event_id,
      principal_id: env.payload["principal_id"],
      definition: definition,
      reason: reason,
      observations: %{}
    }

    Map.put(task, :experiment, %{
      revision: number,
      revisions: Map.put(experiment.revisions, number, revision)
    })
  end

  @doc "A compact summary for task lists and change feeds."
  def summary(%{experiment: experiment}) do
    count =
      Enum.reduce(experiment.revisions, 0, fn {_number, revision}, total ->
        total + map_size(revision.observations)
      end)

    %{revision: experiment.revision, observation_count: count}
  end

  def summary(_task), do: nil

  @doc "The plans and their observations, ordered by revision and measurement time."
  def history(%{experiment: experiment} = task) do
    Map.put(
      summary(task),
      :revisions,
      experiment.revisions |> Enum.sort() |> Enum.map(&compare_revision/1)
    )
  end

  def history(_task), do: nil

  defp experiment(task), do: Map.get(task, :experiment, @empty)

  defp compare_revision({number, revision}) do
    observations =
      revision.observations
      |> Enum.map(fn {id, observation} ->
        Map.merge(observation, %{
          id: id,
          violated_constraints: violations(observation.data, revision.definition["constraints"])
        })
      end)
      |> Enum.sort_by(&{&1.data["observed_at_ms"], &1.id})

    %{revision | observations: observations}
    |> Map.merge(%{
      revision: number,
      best_observation_id: best(observations, revision.definition["objective"])
    })
  end

  defp violations(data, constraints) do
    constraints
    |> Enum.flat_map(fn {id, %{"on" => group, "metric" => metric, "op" => op, "limit" => limit}} ->
      if within?(data[group][metric], op, limit), do: [], else: [id]
    end)
    |> Enum.sort()
  end

  defp within?(value, "at_most", limit), do: value <= limit
  defp within?(value, "at_least", limit), do: value >= limit

  defp best(observations, %{"metric" => metric, "direction" => direction}) do
    feasible = Enum.filter(observations, &(&1.violated_constraints == []))
    value = & &1.data["outputs"][metric]

    result =
      case direction do
        "minimize" -> Enum.min_by(feasible, value, fn -> nil end)
        "maximize" -> Enum.max_by(feasible, value, fn -> nil end)
      end

    result && result.id
  end
end
