"""Congestion on a road corridor with a bottleneck (UXsim)."""

from .validation import integer, number, record, require_runtime

FRAMEWORK = ("uxsim", "1.16.0", "MIT")


def run_traffic(
    vehicles_per_hour=1200,
    demand_hours=0.5,
    length_km=10,
    speed_kmh=72,
    lanes=2,
    bottleneck_lanes=1,
    seed=0,
):
    """The second half of the corridor has ``bottleneck_lanes`` lanes."""
    rate = integer("vehicles_per_hour", vehicles_per_hour, 1, 20_000)
    hours = number("demand_hours", demand_hours, 0.05, 6)
    length = number("length_km", length_km, 1, 200)
    speed = number("speed_kmh", speed_kmh, 10, 130)
    lanes = integer("lanes", lanes, 1, 6)
    bottleneck_lanes = integer("bottleneck_lanes", bottleneck_lanes, 1, 6)
    seed = integer("seed", seed, 0, 2**32 - 1)
    require_runtime("uxsim", FRAMEWORK[1], "traffic")
    from uxsim import World

    demand_seconds = hours * 3600
    free_flow = length / speed * 3600
    # A lane passes at least 0.4 vehicles a second at these speeds.
    clearing = rate * hours / (0.4 * min(lanes, bottleneck_lanes))
    world = World(
        name="",
        deltan=5,
        tmax=int(demand_seconds + 2 * free_flow + 2 * clearing) + 600,
        print_mode=0,
        save_mode=0,
        show_mode=0,
        random_seed=seed,
    )
    for index, name in enumerate(("origin", "middle", "destination")):
        world.addNode(name, index, 0)
    metres_per_second, half = speed / 3.6, length * 500
    for start, end, count in (
        ("origin", "middle", lanes),
        ("middle", "destination", bottleneck_lanes),
    ):
        world.addLink(
            f"{start}-{end}",
            start,
            end,
            half,
            metres_per_second,
            number_of_lanes=count,
        )
    world.adddemand("origin", "destination", 0, demand_seconds, rate / 3600)
    world.exec_simulation()
    analysis = world.analyzer
    analysis.basic_analysis()
    done = int(analysis.trip_completed)
    return record(
        "traffic",
        FRAMEWORK,
        {
            "vehicles_per_hour": rate,
            "demand_hours": hours,
            "length_km": length,
            "speed_kmh": speed,
            "lanes": lanes,
            "bottleneck_lanes": bottleneck_lanes,
            "seed": seed,
        },
        {
            "vehicles": int(analysis.trip_all),
            "completed": done,
            "free_flow_seconds": free_flow,
            "average_travel_seconds": float(analysis.average_travel_time)
            if done
            else None,
            "average_delay_seconds": float(analysis.average_delay) if done else None,
        },
        [
            "Vehicles move in platoons of five; trucks and cars are not distinguished.",
            "One corridor, no signals, incidents or alternative routes.",
        ],
    )
