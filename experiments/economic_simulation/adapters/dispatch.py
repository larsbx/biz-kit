"""First-come vehicle queue (SimPy)."""

from .validation import integer, record, require_runtime, rows

FRAMEWORK = ("simpy", "4.1.2", "MIT")
EXAMPLE = [
    {"id": "job-1", "ready_at": 0, "duration": 60},
    {"id": "job-2", "ready_at": 10, "duration": 30},
    {"id": "job-3", "ready_at": 15, "duration": 45},
]


def run_dispatch(jobs=None, vehicles=1):
    """Assign each ready job to the next free vehicle; times share one integer unit."""
    jobs = rows(
        "jobs",
        EXAMPLE if jobs is None else jobs,
        {"id", "ready_at", "duration"},
        10_000,
    )
    vehicles = integer("vehicles", vehicles, 1, 1000)
    for index, job in enumerate(jobs):
        integer(f"jobs[{index}].ready_at", job["ready_at"], 0, 10**9)
        integer(f"jobs[{index}].duration", job["duration"], 1, 10**9)
    simpy = require_runtime("simpy", FRAMEWORK[1], "dispatch")
    environment = simpy.Environment()
    fleet = simpy.Resource(environment, capacity=vehicles)
    completed = []

    def serve(job):
        yield environment.timeout(job["ready_at"])
        with fleet.request() as turn:
            yield turn
            start = environment.now
            yield environment.timeout(job["duration"])
        completed.append(
            {
                "id": job["id"],
                "start": start,
                "end": environment.now,
                "wait": start - job["ready_at"],
            }
        )

    for job in jobs:
        environment.process(serve(job))
    environment.run()
    makespan = max(row["end"] for row in completed)
    return record(
        "dispatch",
        FRAMEWORK,
        {"jobs": jobs, "vehicles": vehicles},
        {
            "jobs": sorted(completed, key=lambda row: (row["start"], str(row["id"]))),
            "mean_wait": sum(row["wait"] for row in completed) / len(completed),
            "makespan": makespan,
            "utilization": sum(job["duration"] for job in jobs) / (makespan * vehicles),
        },
        [
            "Identical vehicles; duration already includes travel, loading and return.",
            "No breakdowns, shifts, priorities or cancellations.",
        ],
    )
