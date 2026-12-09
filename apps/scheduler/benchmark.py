"""F07 benchmark: synthetic institutions of growing size, run through the solver and the independent validator.

It MEASURES (quality, time, memory); it does not assert an SLA. Numbers depend on the machine and are only comparable on the same one.
Usage: python benchmark.py [--scenario small|medium|large|all] [--time-limit SECONDS] [--seed N] [--workers N] [--json]
No real data is used: every institution is generated from the seed.
"""
import argparse
import json
import random
import resource
import time

from solver import SOLVER_VERSION, solve
from validator import validate

SCENARIOS = {  # groups, spaces, subjects per group, teacher load (sessions per week)
    "small": {"groups": 8, "spaces": 5, "subjects": 6, "load": 18},
    "medium": {"groups": 40, "spaces": 24, "subjects": 8, "load": 20},
    "large": {"groups": 131, "spaces": 69, "subjects": 8, "load": 20},  # the dimensions of the F07 reference institution
}
DAYS, PER_SHIFT, MINUTES = 5, 6, 50


def generate(groups: int, spaces: int, subjects: int, load: int, seed: int) -> dict:
    rng = random.Random(seed)
    blocks = []
    for shift, origin in (("morning", 7 * 60), ("afternoon", 13 * 60)):
        for day in range(1, DAYS + 1):
            for index in range(PER_SHIFT):
                start = origin + index * MINUTES
                blocks.append({"id": f"{shift[0]}{day}{index}", "shiftId": shift, "weekday": day, "start": start, "end": start + MINUTES})
    week = [{"weekday": day, "start": 0, "end": 1440} for day in range(1, DAYS + 1)]
    group_rows = [{"id": f"g{i}", "code": f"G{i}", "size": rng.randint(18, 35), "requiresAccessible": i % 40 == 0} for i in range(groups)]
    space_rows = [{"id": f"s{i}", "code": f"S{i}", "kind": "CLASSROOM", "capacity": rng.randint(36, 45), "accessible": i % 3 == 0, "floorLevel": i % 3,
                   "equipment": {}, "windows": week} for i in range(spaces)]
    requirements, demand = [], 0
    for index, group in enumerate(group_rows):
        for subject in range(subjects):
            sessions = rng.choice([2, 3, 4])
            demand += sessions
            requirements.append({"id": f"{group['id']}:sub{subject}", "kind": "single", "jointSessionId": None, "subjectId": f"sub{subject}", "teacherId": None,
                                 "groupIds": [group["id"]], "occupants": group["size"], "sessionsPerWeek": sessions, "blocksPerSession": 1,
                                 "minutesPerBlock": MINUTES, "rule": None, "assignedSpace": None})
    teacher_count = max(1, -(-demand // load))
    for position, requirement in enumerate(requirements):  # round robin keeps every teacher near the target load
        requirement["teacherId"] = f"t{position % teacher_count}"
    teachers = [{"id": f"t{i}", "code": f"T{i}", "windows": week} for i in range(teacher_count)]
    return {"schemaVersion": 1, "tenantId": "t", "campusId": "c", "periodId": "p", "timezone": "UTC", "blocks": blocks, "groups": group_rows, "teachers": teachers,
            "spaces": space_rows, "reserved": [], "requirements": requirements, "unscheduled": [], "unsupported": {"calendarExceptions": 0, "teacherExceptions": 0}}


def run(name: str, seed: int, time_limit: float, workers: int) -> dict:
    snapshot = generate(seed=seed, **SCENARIOS[name])
    sessions = sum(item["sessionsPerWeek"] for item in snapshot["requirements"])
    started = time.perf_counter()
    result = solve(snapshot, time_limit_s=time_limit, seed=seed, workers=workers)
    elapsed = time.perf_counter() - started
    verdict = validate(snapshot, result["placements"])
    return {
        "scenario": name, "groups": len(snapshot["groups"]), "spaces": len(snapshot["spaces"]), "teachers": len(snapshot["teachers"]), "slots": len(snapshot["blocks"]),
        "sessions": sessions, "placed": verdict["placed"], "placedPercent": round(100 * verdict["placed"] / max(sessions, 1), 1), "valid": verdict["valid"],
        "solverStatus": result["solverStatus"], "completeness": result["completeness"], "seconds": round(elapsed, 2), "timeLimit": time_limit,
        "peakMemoryMB": round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024), "workers": workers, "seed": seed, "solver": SOLVER_VERSION,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--scenario", choices=[*SCENARIOS, "all"], default="all")
    parser.add_argument("--time-limit", type=float, default=30.0)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--workers", type=int, default=1)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    rows = [run(name, args.seed, args.time_limit, args.workers) for name in (SCENARIOS if args.scenario == "all" else [args.scenario])]
    if args.json:
        print(json.dumps(rows, indent=2))
        return
    print("| scenario | groups | spaces | teachers | sessions | placed | valid | solver | completeness | s | MB |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for row in rows:
        print(f"| {row['scenario']} | {row['groups']} | {row['spaces']} | {row['teachers']} | {row['sessions']} | {row['placed']} ({row['placedPercent']}%) | {row['valid']} "
              f"| {row['solverStatus']} | {row['completeness']} | {row['seconds']} | {row['peakMemoryMB']} |")


if __name__ == "__main__":
    main()
