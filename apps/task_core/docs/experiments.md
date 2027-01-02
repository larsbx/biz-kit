# Experiment tasks

Use an experiment when the work should produce business measurements you can
compare. The task still carries its normal title, description, workflow,
and Definition of Done. For example, the Definition of Done might require
completing and reviewing a two-week pickup trial. The experiment tracks
whether longer windows improved pickups within the labor budget.

Send these action fields to the Task Host's existing project commands
endpoint, `POST /api/v1/chapters/:c/tenants/:t/projects/:p/commands`.
Include the operator's `key_id` and sign and submit the held command using
the normal device flow. For `mix coop.task act`, use the examples below as
`request`. Use the same fields minus `action` as `expect` before adding
session and device options. An adopted blueprint can use the `definition`
object as the task's `experiment` field.

## Define or revise the plan

```json
{
  "action": "define_experiment",
  "task_id": "pickup-trial",
  "expected_experiment_revision": 0,
  "reason": "Test whether a longer pickup window fits the existing staffing budget.",
  "definition": {
    "hypotheses": ["A longer pickup window increases the share of orders picked up."],
    "inputs": {"window": "minutes", "labor_cost": "USD cents"},
    "outputs": {"pickup_rate": "basis points"},
    "objective": {"metric": "pickup_rate", "direction": "maximize"},
    "constraints": {
      "labor_budget": {"on": "inputs", "metric": "labor_cost", "op": "at_most", "limit": 6000},
      "minimum_pickup": {"on": "outputs", "metric": "pickup_rate", "op": "at_least", "limit": 9000}
    }
  }
}
```

Use revision zero for the first definition on an existing task. To adapt
the experiment, submit the full new definition with the current revision and
the reason for the change. The ledger refuses a stale edit at preparation or
append. The objective names one output and uses `maximize` or `minimize`.
Constraints name an input or output, use inclusive limits, and may be empty.
Choose integer units such as cents or basis points for fractional
measurements. Measurements and limits use signed integers in the JSON
safe-integer range.

## Record a measurement

```json
{
  "action": "record_experiment_observation",
  "task_id": "pickup-trial",
  "experiment_revision": 1,
  "observation_id": "week-1-evening",
  "observation": {
    "observed_at_ms": 1798761600000,
    "source": "Pickup register, week 1 evening report",
    "context": "Holiday week, one staff member absent.",
    "inputs": {"window": 45, "labor_cost": 5700},
    "outputs": {"pickup_rate": 9350}
  }
}
```

Record every declared input and output using the plan's units. Use a stable
observation ID within that revision. A duplicate ID is refused, and the
existing observation remains available in the task view. The measurement
time is Unix milliseconds. The source is an operator-supplied reference, and
context is optional. A delayed report may cite a previous revision or arrive
after task completion. Completed tasks stop accepting plan changes.
Cancelled tasks stop accepting both commands.

## Read the results

`mix coop.task show` and the scoped `GET …/tasks/:task_id/view` response
include all revisions in the task's `experiment` field. The task list and
change feed show the current revision and total observation count. Each
revision in the full view includes its signed definition and observations
with the IDs of any constraints they violated. The best observation is the
one with the strongest objective value among the observations that met all
constraints. Equal values favor the earliest observation, then the lowest ID.
Record the baseline as an observation under the same plan if you want it
included in that comparison. A change in metric definition, units, or
constraints starts a new comparison. A ranking describes recorded results.
The task's Definition of Done and evidence review still govern task completion.
