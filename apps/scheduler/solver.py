"""CP-SAT scheduling engine (F07, RF-05.03..05.05). Hard rules are constraints, never penalties (BR-11). The objective is
lexicographic: first the number of placed sessions, then the weighted preference penalties; the weights are fixed and versioned.
The solver never validates itself: the caller must run `validator.validate` on the output.

Statuses are kept apart (SCHEDULING_ENGINE v1.1): solverStatus optimal|feasible|infeasible|unknown, completeness
complete|partial|none. A timeout is a reason to stop, never a proof of infeasibility."""
from __future__ import annotations

from collections import defaultdict
from typing import Any

from ortools.sat.python import cp_model

SOLVER_VERSION = "f07-cpsat-2"
MAX_MODEL_SIZE = 150_000  # variables the exact model may have; above it the constructive answer is returned (measured in benchmark.py)
DAY = 1440
WEIGHTS = {"assigned": "dominant", "preferredFloor": 1, "preferredSpace": 1}  # versioned with SOLVER_VERSION


def _covered(windows: list[dict], weekday: int, start: int, end: int) -> bool:
    spans = sorted((w["start"], w["end"]) for w in windows if w["weekday"] == weekday)
    merged: list[list[int]] = []
    for s, e in spans:
        if merged and s <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], e)
        else:
            merged.append([s, e])
    return any(s <= start and end <= e for s, e in merged)


def _slots(blocks: list[dict], count: int) -> list[dict]:
    """Every run of `count` adjacent blocks of one shift and weekday (no gap between them)."""
    by_day: dict[tuple[str, int], list[dict]] = defaultdict(list)
    for block in blocks:
        by_day[(block["shiftId"], block["weekday"])].append(block)
    result = []
    for run in by_day.values():
        run.sort(key=lambda b: b["start"])
        for i in range(len(run) - count + 1):
            chunk = run[i:i + count]
            if all(chunk[k]["end"] == chunk[k + 1]["start"] for k in range(count - 1)):
                result.append({"weekday": chunk[0]["weekday"], "start": chunk[0]["start"], "end": chunk[-1]["end"], "blockIds": [b["id"] for b in chunk]})
    result.sort(key=lambda s: (s["weekday"], s["start"]))
    return result


def _greedy(instances: list[dict[str, Any]]) -> dict[int, tuple[int, str]]:
    """Constructive heuristic: places the most constrained sessions first without ever breaking a hard rule.

    It never claims optimality; it gives CP-SAT a starting hint and an honest `feasible` answer when the exact model is too large.
    Returns {instance index: (slot index, space id)}.
    """
    busy: dict[tuple[str, str], list[tuple[int, int, int]]] = defaultdict(list)

    def free(key: tuple[str, str], slot: dict) -> bool:
        return all(not (w == slot["weekday"] and a < slot["end"] and slot["start"] < b) for w, a, b in busy[key])

    chosen: dict[int, tuple[int, str]] = {}
    days_used: dict[str, set[int]] = defaultdict(set)
    group_load: dict[tuple[str, int], int] = defaultdict(int)
    order = sorted(range(len(instances)), key=lambda i: (len(instances[i]["usable"]), -instances[i]["req"]["blocksPerSession"], -len(instances[i]["req"]["groupIds"]), i))
    for idx in order:
        inst = instances[idx]
        req = inst["req"]
        slots = sorted(range(len(inst["usable"])), key=lambda i: (
            inst["usable"][i][0]["weekday"] in days_used[req["id"]],
            max((group_load[(g, inst["usable"][i][0]["weekday"])] for g in req["groupIds"]), default=0),
            inst["usable"][i][0]["weekday"], inst["usable"][i][0]["start"]))
        for i in slots:
            slot, compatible = inst["usable"][i]
            if not free(("t", req["teacherId"]), slot) or any(not free(("g", g), slot) for g in req["groupIds"]):
                continue
            rule = req.get("rule")
            candidates = sorted((sp for sp in compatible if free(("s", sp["id"]), slot)), key=lambda sp: (
                sp["id"] != inst["preferred"], bool(rule and rule.get("preferredFloor") is not None and sp["floorLevel"] != rule["preferredFloor"]), sp["capacity"], sp["id"]))
            if not candidates:
                continue
            space = candidates[0]
            span = (slot["weekday"], slot["start"], slot["end"])
            busy[("t", req["teacherId"])].append(span)
            for g in req["groupIds"]:
                busy[("g", g)].append(span)
                group_load[(g, slot["weekday"])] += 1
            busy[("s", space["id"])].append(span)
            days_used[req["id"]].add(slot["weekday"])
            chosen[idx] = (i, space["id"])
            break
    return chosen


def solve(snapshot: dict[str, Any], *, time_limit_s: float = 10.0, seed: int = 0, workers: int = 1, require_complete: bool = False) -> dict[str, Any]:
    spaces = {s["id"]: s for s in snapshot["spaces"]}
    teachers = {t["id"]: t for t in snapshot["teachers"]}
    groups = {g["id"]: g for g in snapshot["groups"]}
    reserved: dict[str, list[dict]] = defaultdict(list)
    for item in snapshot["reserved"]:
        reserved[item["spaceId"]].append(item)

    def space_ok_for_slot(space: dict, slot: dict, occupants: int) -> bool:
        if not _covered(space["windows"], slot["weekday"], slot["start"], slot["end"]):
            return False
        taken = 0
        for item in reserved[space["id"]]:
            if item["weekday"] == slot["weekday"] and item["start"] < slot["end"] and slot["start"] < item["end"]:
                if item["seats"] is None:
                    return False
                taken += item["seats"]
        return space["capacity"] - taken >= occupants

    model = cp_model.CpModel()
    instances: list[dict[str, Any]] = []
    unplaced: list[dict[str, Any]] = []
    slot_cache: dict[int, list[dict]] = {}

    for req in snapshot["requirements"]:
        n = req["blocksPerSession"]
        slots = slot_cache.setdefault(n, _slots(snapshot["blocks"], n))
        teacher = teachers.get(req["teacherId"])
        rule = req.get("rule")
        wanted = rule["kind"] if rule else "CLASSROOM"
        assigned = req.get("assignedSpace")
        locked = assigned["spaceId"] if assigned and assigned["locked"] and assigned["valid"] else None
        needs_access = any(groups.get(g, {}).get("requiresAccessible") for g in req["groupIds"])
        eliminated = {"teacher_unavailable": 0, "no_compatible_space": 0}
        spaces_ok = []
        for space in spaces.values():
            if locked is not None and space["id"] != locked:
                continue
            if space["kind"] != wanted or space["capacity"] < req["occupants"] or (needs_access and not space["accessible"]):
                continue
            if rule and any(space["equipment"].get(e, 0) < q for e, q in rule["equipment"].items()):
                continue
            spaces_ok.append(space)
        usable: list[tuple[dict, list[dict]]] = []
        for slot in slots:
            if teacher is None or not _covered(teacher["windows"], slot["weekday"], slot["start"], slot["end"]):
                eliminated["teacher_unavailable"] += 1
                continue
            compatible = [s for s in spaces_ok if space_ok_for_slot(s, slot, req["occupants"])]
            if not compatible:
                eliminated["no_compatible_space"] += 1
                continue
            usable.append((slot, compatible))
        for k in range(req["sessionsPerWeek"]):
            label = f"{req['id']}#{k}"
            if not usable:
                unplaced.append({"requirementId": req["id"], "occurrence": k, "reason": "no_candidates",
                                 "detail": {"slots": len(slots), "spacesByType": len(spaces_ok), **eliminated}})
                continue
            instances.append({"req": req, "k": k, "label": label, "usable": usable, "spaces_ok": spaces_ok, "preferred": assigned["spaceId"] if assigned and not assigned["locked"] else None})

    total = len(instances) + len(unplaced)
    if require_complete and unplaced:
        # A complete solution cannot exist: some session has no candidate at all (shown by the filters, not by a search).
        extra = [{"requirementId": i["req"]["id"], "occurrence": i["k"], "reason": "not_attempted", "detail": {}} for i in instances]
        return _result("completed", "infeasible", "none", [], unplaced + extra, {"assigned": 0, "total": total, "penalties": {}}, time_limit_s, seed, workers, require_complete,
                       {"proof": "a session has no candidate after the hard filters"})
    if not instances:
        return _result("completed", "optimal", "none" if total else "complete", [], unplaced, {"assigned": 0, "total": total, "penalties": {}}, time_limit_s, seed, workers, require_complete, None)

    warm = _greedy(instances)
    model_size = sum(len(inst["usable"]) + 2 * len(inst["spaces_ok"]) for inst in instances)

    def from_choice(choice: dict[int, tuple[int, str]], status_name: str, stats: dict[str, Any]) -> dict[str, Any]:
        placed, rest = [], list(unplaced)
        for idx, inst in enumerate(instances):
            if idx in choice:
                slot_i, space_id = choice[idx]
                placed.append({"requirementId": inst["req"]["id"], "occurrence": inst["k"], "blockIds": inst["usable"][slot_i][0]["blockIds"], "spaceId": space_id})
            else:
                rest.append({"requirementId": inst["req"]["id"], "occurrence": inst["k"], "reason": "not_placed_in_best_solution",
                             "detail": {"provenMaximum": False, "note": "heuristic result: no cause is claimed and no optimality is claimed"}})
        full = "complete" if len(placed) == total and not snapshot["unscheduled"] else ("partial" if placed else "none")
        return _result("completed", status_name, full, placed, rest, {"assigned": len(placed), "total": total, "penalties": {}}, time_limit_s, seed, workers, require_complete, stats)

    if model_size > MAX_MODEL_SIZE:
        # The exact model would not fit. The constructive answer is valid but not proven optimal; a demanded complete schedule that the
        # heuristic could not reach is "unknown" (not infeasible): nothing was proved.
        stats = {"engine": "constructive", "reason": "model_too_large", "modelSize": model_size, "limit": MAX_MODEL_SIZE}
        if require_complete and len(warm) < len(instances):
            return _result("completed", "unknown", "none", [], unplaced + [{"requirementId": i["req"]["id"], "occurrence": i["k"], "reason": "no_solution_found",
                           "detail": {"note": "instance too large for the exact engine; this is not a proof of infeasibility"}} for i in instances],
                           {"assigned": 0, "total": total, "penalties": {}}, time_limit_s, seed, workers, require_complete, stats)
        return from_choice(warm, "feasible", stats)

    a = []
    teacher_iv: dict[str, list] = defaultdict(list)
    group_iv: dict[str, list] = defaultdict(list)
    space_iv: dict[str, list] = defaultdict(list)
    penalties = []
    penalty_kinds: list[tuple[Any, str]] = []
    xs: list[dict[int, Any]] = []
    zs: list[dict[str, Any]] = []
    starts, ends = [], []
    for idx, inst in enumerate(instances):
        present = model.NewBoolVar(f"a{idx}")
        a.append(present)
        x = {i: model.NewBoolVar(f"x{idx}_{i}") for i in range(len(inst["usable"]))}
        z = {s["id"]: model.NewBoolVar(f"z{idx}_{s['id'][:8]}") for s in inst["spaces_ok"]}
        xs.append(x); zs.append(z)
        model.Add(sum(x.values()) == present)
        model.Add(sum(z.values()) == present)
        for i, (slot, compatible) in enumerate(inst["usable"]):
            model.Add(x[i] <= sum(z[s["id"]] for s in compatible))
        # Spaces that are not compatible with the chosen slot are excluded slot by slot.
        for s in inst["spaces_ok"]:
            allowed = [i for i, (_, compatible) in enumerate(inst["usable"]) if any(c["id"] == s["id"] for c in compatible)]
            if len(allowed) < len(inst["usable"]):
                forbidden = [i for i in x if i not in allowed]
                for i in forbidden:
                    model.Add(x[i] + z[s["id"]] <= 1)
        horizon = 8 * DAY
        start = model.NewIntVar(0, horizon, f"start{idx}")
        end = model.NewIntVar(0, horizon, f"end{idx}")
        size = model.NewIntVar(0, DAY, f"size{idx}")
        model.Add(start == sum(x[i] * (slot["weekday"] * DAY + slot["start"]) for i, (slot, _) in enumerate(inst["usable"])))
        model.Add(end == sum(x[i] * (slot["weekday"] * DAY + slot["end"]) for i, (slot, _) in enumerate(inst["usable"])))
        model.Add(size == end - start)
        starts.append(start); ends.append(end)
        req = inst["req"]
        interval = model.NewOptionalIntervalVar(start, size, end, present, f"i{idx}")
        teacher_iv[req["teacherId"]].append(interval)
        for g in req["groupIds"]:
            group_iv[g].append(interval)
        for s in inst["spaces_ok"]:
            space_iv[s["id"]].append(model.NewOptionalIntervalVar(start, size, end, z[s["id"]], f"s{idx}_{s['id'][:8]}"))
        rule = req.get("rule")
        for s in inst["spaces_ok"]:
            if rule and rule.get("preferredFloor") is not None and s["floorLevel"] != rule["preferredFloor"]:
                penalties.append(z[s["id"]]); penalty_kinds.append((z[s["id"]], "preferredFloor"))
            if inst["preferred"] is not None and s["id"] != inst["preferred"]:
                penalties.append(z[s["id"]]); penalty_kinds.append((z[s["id"]], "preferredSpace"))
    for group in (teacher_iv, group_iv, space_iv):
        for intervals in group.values():
            if len(intervals) > 1:
                model.AddNoOverlap(intervals)
    # Symmetry: occurrences of one requirement are used in order and start in increasing order.
    by_req: dict[str, list[int]] = defaultdict(list)
    for idx, inst in enumerate(instances):
        by_req[inst["req"]["id"]].append(idx)
    for members in by_req.values():
        for left, right in zip(members, members[1:]):
            model.Add(a[left] >= a[right])
            model.Add(starts[left] + 1 <= starts[right]).OnlyEnforceIf([a[left], a[right]])
    if require_complete:
        for present in a:
            model.Add(present == 1)
    big = len(penalties) + 1
    model.Maximize(big * sum(a) - sum(penalties))
    for idx in range(len(instances)):
        placed_here = idx in warm
        model.AddHint(a[idx], 1 if placed_here else 0)
        for i, var in xs[idx].items():
            model.AddHint(var, 1 if placed_here and warm[idx][0] == i else 0)
        for space_id, var in zs[idx].items():
            model.AddHint(var, 1 if placed_here and warm[idx][1] == space_id else 0)
    solver = cp_model.CpSolver()
    solver.parameters.max_time_in_seconds = float(time_limit_s)
    solver.parameters.random_seed = int(seed)
    solver.parameters.num_workers = int(workers)
    status = solver.Solve(model)
    if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE, cp_model.INFEASIBLE) and warm and not require_complete:
        return from_choice(warm, "feasible", {"engine": "constructive", "reason": "exact_search_inconclusive", "wallTimeS": round(solver.WallTime(), 3)})
    name = {cp_model.OPTIMAL: "optimal", cp_model.FEASIBLE: "feasible", cp_model.INFEASIBLE: "infeasible"}.get(status, "unknown")
    placements: list[dict[str, Any]] = []
    if status in (cp_model.OPTIMAL, cp_model.FEASIBLE):
        for idx, inst in enumerate(instances):
            if not solver.Value(a[idx]):
                unplaced.append({"requirementId": inst["req"]["id"], "occurrence": inst["k"], "reason": "not_placed_in_best_solution",
                                 "detail": {"provenMaximum": name == "optimal", "note": "no cause is claimed beyond the best solution found"}})
                continue
            slot_i = next(i for i, v in xs[idx].items() if solver.Value(v))
            space_id = next(s for s, v in zs[idx].items() if solver.Value(v))
            placements.append({"requirementId": inst["req"]["id"], "occurrence": inst["k"], "blockIds": inst["usable"][slot_i][0]["blockIds"], "spaceId": space_id})
        score_pen: dict[str, int] = defaultdict(int)
        for var, kind in penalty_kinds:
            score_pen[kind] += solver.Value(var)
        score = {"assigned": len(placements), "total": total, "penalties": dict(score_pen)}
    else:
        for inst in instances:
            unplaced.append({"requirementId": inst["req"]["id"], "occurrence": inst["k"], "reason": "no_solution_found", "detail": {"note": "the search ended without a solution; this is not a proof of infeasibility" if name == "unknown" else "proved infeasible"}})
        score = {"assigned": 0, "total": total, "penalties": {}}
    completeness = "none" if not placements else ("complete" if len(placements) == total and not snapshot["unscheduled"] else "partial")
    return _result("completed", name, completeness, placements, unplaced, score, time_limit_s, seed, workers, require_complete, {"wallTimeS": round(solver.WallTime(), 3), "branches": solver.NumBranches()})


def _result(job: str, solver_status: str, completeness: str, placements: list, unplaced: list, score: dict, limit: float, seed: int, workers: int, require_complete: bool, stats: Any) -> dict[str, Any]:
    return {"jobStatus": job, "solverStatus": solver_status, "completeness": completeness, "placements": placements, "unplaced": unplaced, "score": score,
            "solver": {"version": SOLVER_VERSION, "weights": WEIGHTS, "timeLimitS": limit, "seed": seed, "workers": workers, "requireComplete": require_complete}, "stats": stats}
