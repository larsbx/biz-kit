defmodule TaskCore.Steps do
  @moduledoc """
  A person's lifecycle step on a task, as the command they sign
  (docs/architecture/2026-10-19-lifecycle.md). Pure.

    * propose → `TaskProposedV1` (inbox → proposed);
    * acknowledge the SOP → `TaskSOPAcknowledgedV1`, citing a custody
      receipt of the SOP the readiness definition names;
    * queue → `TaskQueuedV1` (proposed → queued);
    * ready → `TaskReadyV1` (queued → ready), citing a custody receipt for
      each required input;
    * revoke a delegation they made → `TaskDelegationRevokedV1`;
    * adopt an intake catalogue, as the project's owner →
      `TaskIntakeCatalogueAdoptedV1`, with the catalogue the host stores
      under the digest, normalized (docs/architecture/2026-11-02-typed-intake.md);
    * record custody of an artifact they stored → `ArtifactCustodyRecordedV1`
      (docs/architecture/2026-10-19-uploads.md), which the ledger admits
      only once the bytes are in the store.

  Execution (docs/architecture/2026-10-19-execution.md):

    * start → `TaskStartedV1` (ready → in_progress);
    * agree to a typed Definition of Done, as the task's proposer →
      `TaskDoDAgreedV1`, citing the current definition
      (docs/architecture/2026-11-02-typed-intake.md);
    * submit evidence → `TaskEvidenceSubmittedV2`, citing a custody receipt
      for each criterion of the Definition of Done; the evidence is each
      receipt's digest;
    * review, as a reviewer → `TaskDoDReviewedV1`, accepting or refusing the
      current submission with a reason;
    * complete → `TaskCompletedV1` (in_progress → completed), citing the
      review that accepted it.

  Running a workflow (docs/architecture/2026-10-20-hierarchy-and-blueprints.md):

    * instantiate → `TaskWorkflowInstantiatedV1`, a run of a roadmap's
      workflow under the blueprint revision now governing it, naming a new
      task for each of its definitions.

  Todos (`TaskCore.Todos`), each expecting the todo's own version rather
  than the task's:

    * add a todo → `TaskTodoAddedV1`, with a title and the todos it depends on;
    * revise a todo → `TaskTodoRevisedV1`, optionally at the version the caller read;
    * complete a todo → `TaskTodoCompletedV1`;
    * drop a todo → `TaskTodoDroppedV1`, with a reason.

  Calling it off (docs/architecture/2026-10-19-cancel-reopen.md):

    * cancel → `TaskCancelledV1` before the work starts, with a reason;
    * reopen → `TaskReopenedV1` (in_progress → queued), with a reason.

  Each task step expects the task's current version, so one prepared before
  someone else changed the task is refused as stale. Whether the step is
  allowed (the state, a Definition of Done, a matching receipt, finished
  predecessors, an accepting review) is the ledger's to say, as for any
  command, before anyone signs.
  """

  @type action ::
          {:propose, String.t()}
          | {:acknowledge_sop, String.t(), String.t()}
          | {:queue, String.t()}
          | {:ready, String.t(), %{String.t() => String.t()}}
          | {:start, String.t()}
          | {:agree_dod, String.t()}
          | {:submit_evidence, String.t(), %{String.t() => String.t()}}
          | {:attest_artifact, String.t(), map()}
          | {:review, String.t(), String.t(), String.t()}
          | {:complete, String.t(), String.t()}
          | {:cancel, String.t(), String.t()}
          | {:reopen, String.t(), String.t()}
          | {:revoke_delegation, String.t()}
          | {:record_custody, <<_::256>>}
          | {:adopt_catalogue, <<_::256>>, map()}
          | {:instantiate, String.t(), String.t(), String.t(), %{String.t() => String.t()}}
          | {:add_todo, String.t(), String.t(), String.t(), [String.t()]}
          | {:revise_todo, String.t(), String.t(), String.t(), [String.t()]}
          | {:revise_todo, String.t(), String.t(), String.t(), [String.t()], pos_integer()}
          | {:complete_todo, String.t(), String.t()}
          | {:drop_todo, String.t(), String.t(), String.t()}
          | {:define_experiment, String.t(), non_neg_integer(), map(), String.t()}
          | {:record_experiment_observation, String.t(), pos_integer(), String.t(), map()}

  @experiment_types ~w(TaskExperimentDefinedV1 TaskExperimentObservedV1)

  # These commands omit the lifecycle protocol version. Experiments also
  # use their own revision instead of the task's expected version.
  @unversioned ~w(TaskDoDAgreedV1 TaskEvidenceSubmittedV2 TaskDoDReviewedV1
                  ArtifactCustodyRecordedV1 TaskIntakeCatalogueAdoptedV1 TaskArtifactSourceAttestedV1) ++
                 @experiment_types

  @spec command(map(), TaskCore.State.scope(), action(), map()) ::
          {:ok, String.t(), map()} | {:error, term()}
  def command(_o, {_chapter, tenant, project}, {:record_custody, digest}, actor) do
    {:ok, "ArtifactCustodyRecordedV1",
     actor
     |> versioned("ArtifactCustodyRecordedV1")
     |> Map.merge(%{
       "tenant_id" => tenant,
       "project_id" => project,
       "artifact_digest" => {:bytes, digest}
     })}
  end

  # Whether the signer owns the project, and the host holds this catalogue
  # under the digest, is the ledger's check.
  def command(_o, {_chapter, tenant, project}, {:adopt_catalogue, digest, catalogue}, actor) do
    with {:ok, normal} <- TaskCore.Intake.normalize_catalogue(catalogue) do
      {:ok, "TaskIntakeCatalogueAdoptedV1",
       actor
       |> versioned("TaskIntakeCatalogueAdoptedV1")
       |> Map.merge(%{
         "tenant_id" => tenant,
         "project_id" => project,
         "catalogue_digest" => {:bytes, digest},
         "catalogue" => normal
       })}
    end
  end

  # A workflow run under its current revision: `task_ids` names a new task
  # for each of the workflow's definitions.
  def command(
        _o,
        {_chapter, tenant, project},
        {:instantiate, revision, roadmap, workflow, ids},
        actor
      ) do
    {:ok, "TaskWorkflowInstantiatedV1",
     Map.merge(actor, %{
       "tenant_id" => tenant,
       "project_id" => project,
       "revision_event_id" => revision,
       "roadmap_key" => roadmap,
       "workflow_id" => workflow,
       "task_ids" => ids
     })}
  end

  def command(o, {chapter, tenant, project}, action, actor)
      when elem(action, 0) in [:add_todo, :revise_todo, :complete_todo, :drop_todo] do
    {task_id, todo_id} = {elem(action, 1), elem(action, 2)}

    with %{} = task <- o.tasks[{chapter, tenant, project, task_id}] || {:error, :unknown_task},
         {:ok, type, fields} <- todo_step(task, action) do
      {:ok, type,
       actor
       |> Map.delete("lifecycle_version")
       |> Map.merge(%{
         "tenant_id" => tenant,
         "project_id" => project,
         "task_id" => task_id,
         "todo_id" => todo_id
       })
       |> Map.merge(fields)}
    end
  end

  def command(o, {chapter, tenant, project}, {:revoke_delegation, id}, actor) do
    case o.delegations[id] do
      %{chapter_id: ^chapter, tenant_id: ^tenant, project_id: ^project} ->
        {:ok, "TaskDelegationRevokedV1",
         Map.merge(actor, %{
           "tenant_id" => tenant,
           "project_id" => project,
           "delegation_event_id" => id
         })}

      _ ->
        {:error, :unknown_delegation}
    end
  end

  def command(o, {chapter, tenant, project}, action, actor) do
    task_id = elem(action, 1)

    with %{} = task <- o.tasks[{chapter, tenant, project, task_id}] || {:error, :unknown_task},
         {:ok, type, fields} <- step(o, task, action) do
      {:ok, type,
       actor
       |> versioned(type)
       |> Map.merge(%{
         "tenant_id" => tenant,
         "project_id" => project,
         "task_id" => task_id
       })
       |> task_version(type, task.version)
       |> Map.merge(fields)}
    end
  end

  defp todo_step(_task, {:add_todo, _, _, title, depends_on}),
    do: {:ok, "TaskTodoAddedV1", %{"title" => title, "depends_on" => depends_on}}

  defp todo_step(_task, {:revise_todo, _, _, title, depends_on, expected}) do
    {:ok, "TaskTodoRevisedV1",
     %{"title" => title, "depends_on" => depends_on, "expected_todo_version" => expected}}
  end

  defp todo_step(task, action) do
    case task.todos[elem(action, 2)] do
      nil ->
        {:error, :unknown_todo}

      todo ->
        {:ok, todo_type(action),
         Map.put(todo_fields(action), "expected_todo_version", todo.version)}
    end
  end

  defp todo_type({:revise_todo, _, _, _, _}), do: "TaskTodoRevisedV1"
  defp todo_type({:complete_todo, _, _}), do: "TaskTodoCompletedV1"
  defp todo_type({:drop_todo, _, _, _}), do: "TaskTodoDroppedV1"

  defp todo_fields({:revise_todo, _, _, title, depends_on}),
    do: %{"title" => title, "depends_on" => depends_on}

  defp todo_fields({:drop_todo, _, _, reason}), do: %{"reason" => reason}
  defp todo_fields(_action), do: %{}

  defp versioned(actor, type) when type in @unversioned,
    do: Map.delete(actor, "lifecycle_version")

  defp versioned(actor, _type), do: actor

  defp task_version(payload, type, _version) when type in @experiment_types,
    do: payload

  defp task_version(payload, _type, version), do: Map.put(payload, "expected_version", version)

  defp step(_o, _task, {:propose, _}), do: {:ok, "TaskProposedV1", %{}}
  defp step(_o, _task, {:queue, _}), do: {:ok, "TaskQueuedV1", %{}}
  defp step(_o, _task, {:start, _}), do: {:ok, "TaskStartedV1", %{}}

  defp step(_o, _task, {:acknowledge_sop, _, receipt}),
    do: {:ok, "TaskSOPAcknowledgedV1", %{"custody_receipt_id" => receipt}}

  defp step(_o, _task, {:ready, _, receipts}),
    do: {:ok, "TaskReadyV1", %{"custody_receipts" => receipts}}

  defp step(_o, _task, {:cancel, _, reason}), do: {:ok, "TaskCancelledV1", %{"reason" => reason}}
  defp step(_o, _task, {:reopen, _, reason}), do: {:ok, "TaskReopenedV1", %{"reason" => reason}}

  defp step(_o, _task, {:complete, _, review}),
    do: {:ok, "TaskCompletedV1", %{"review_event_id" => review}}

  defp step(_o, _task, {:define_experiment, _, revision, definition, reason}),
    do:
      {:ok, "TaskExperimentDefinedV1",
       %{
         "expected_experiment_revision" => revision,
         "definition" => definition,
         "reason" => reason
       }}

  defp step(_o, _task, {:record_experiment_observation, _, revision, id, observation}),
    do:
      {:ok, "TaskExperimentObservedV1",
       %{
         "experiment_revision" => revision,
         "observation_id" => id,
         "observation" => observation
       }}

  defp step(_o, _task, {:attest_artifact, _, fields}) do
    {:ok, "TaskArtifactSourceAttestedV1",
     Map.take(
       fields,
       ~w(name custody_receipt_id artifact_digest size_bytes repository commit tree path)
     )}
  end

  defp step(_o, %{dod: %{} = dod}, {:agree_dod, _}),
    do: {:ok, "TaskDoDAgreedV1", %{"definition_event_id" => dod.event_id}}

  defp step(o, %{dod: %{} = dod}, {:submit_evidence, _, receipts}) do
    with {:ok, evidence} <- evidence(o.custody_receipts, receipts) do
      {:ok, "TaskEvidenceSubmittedV2",
       %{
         "definition_event_id" => dod.event_id,
         "evidence" => evidence,
         "custody_receipts" => receipts
       }}
    end
  end

  defp step(_o, %{dod: %{submission: %{} = s} = dod}, {:review, _, decision, reason}) do
    {:ok, "TaskDoDReviewedV1",
     %{
       "definition_event_id" => dod.event_id,
       "submission_event_id" => s.event_id,
       "decision" => decision,
       "reason" => reason
     }}
  end

  defp step(_o, _task, {:agree_dod, _}), do: {:error, {:invalid, :dod_not_defined}}
  defp step(_o, _task, {:submit_evidence, _, _}), do: {:error, {:invalid, :dod_not_defined}}
  defp step(_o, _task, {:review, _, _, _}), do: {:error, {:invalid, :dod_submission_mismatch}}

  # Each criterion's evidence is the digest its receipt holds; whether the
  # receipt is in this project and its bytes are there is the ledger's check.
  defp evidence(known, receipts) do
    Enum.reduce_while(receipts, {:ok, %{}}, fn {criterion, id}, {:ok, acc} ->
      case known[id] do
        %{digest: digest} -> {:cont, {:ok, Map.put(acc, criterion, digest)}}
        nil -> {:halt, {:error, {:invalid, :unknown_custody_receipt}}}
      end
    end)
  end
end
