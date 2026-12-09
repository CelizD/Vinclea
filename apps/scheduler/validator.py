"""Independent validator (F07, RF-05.03). It shares NO code with the solver: it only reads the snapshot document and a list of
placements and re-derives every hard rule from scratch. Times are minutes of the local day; the week is weekday * 1440 + minute.
Half-open intervals [start, end): adjacency is allowed, overlap is not (BR-05).

A placement is {"requirementId", "occurrence", "blockIds": [...], "spaceId"}. The verdict never claims more than it checked."""
from __future__ import annotations

from collections import defaultdict
from typing import Any

DAY = 1440


def _covered(windows: list[dict], weekday: int, start: int, end: int) -> bool:
    """True when [start, end) lies inside the union of the windows of that weekday (adjacent windows are merged)."""
    spans = sorted((w["start"], w["end"]) for w in windows if w["weekday"] == weekday)
    merged: list[list[int]] = []
    for s, e in spans:
        if merged and s <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], e)
        else:
            merged.append([s, e])
    return any(s <= start and end <= e for s, e in merged)


def _overlap(a: tuple[int, int], b: tuple[int, int]) -> bool:
    return a[0] < b[1] and b[0] < a[1]


def validate(snapshot: dict[str, Any], placements: list[dict[str, Any]], *, require_complete: bool = False) -> dict[str, Any]:
    violations: list[dict[str, Any]] = []

    def bad(code: str, **detail: Any) -> None:
        violations.append({"code": code, **detail})

    blocks = {b["id"]: b for b in snapshot["blocks"]}
    groups = {g["id"]: g for g in snapshot["groups"]}
    teachers = {t["id"]: t for t in snapshot["teachers"]}
    spaces = {s["id"]: s for s in snapshot["spaces"]}
    reqs = {r["id"]: r for r in snapshot["requirements"]}
    reserved: dict[str, list[dict]] = defaultdict(list)
    for item in snapshot["reserved"]:
        reserved[item["spaceId"]].append(item)

    seen: set[tuple[str, int]] = set()
    teacher_use: dict[str, list[tuple[tuple[int, int], str]]] = defaultdict(list)
    group_use: dict[str, list[tuple[tuple[int, int], str]]] = defaultdict(list)
    space_use: dict[str, list[tuple[tuple[int, int], str]]] = defaultdict(list)
    counted: dict[str, int] = defaultdict(int)

    for placement in placements:
        rid, occ = placement.get("requirementId"), placement.get("occurrence")
        label = f"{rid}#{occ}"
        req = reqs.get(rid)
        if req is None:
            bad("unknown_requirement", entity=label)
            continue
        if not isinstance(occ, int) or isinstance(occ, bool) or not 0 <= occ < req["sessionsPerWeek"]:
            bad("occurrence_out_of_range", entity=label)
            continue
        if (rid, occ) in seen:
            bad("duplicate_placement", entity=label)
            continue
        seen.add((rid, occ))
        counted[rid] += 1

        ids = placement.get("blockIds")
        chosen = [blocks.get(b) for b in ids] if isinstance(ids, list) else []
        if not isinstance(ids, list) or len(ids) != req["blocksPerSession"] or any(b is None for b in chosen) or len(set(ids)) != len(ids):
            bad("blocks_invalid", entity=label, expected=req["blocksPerSession"])
            continue
        chosen.sort(key=lambda b: b["start"])
        if len({b["weekday"] for b in chosen}) != 1 or len({b["shiftId"] for b in chosen}) != 1:
            bad("blocks_not_same_day_and_shift", entity=label)
            continue
        if any(chosen[i]["end"] != chosen[i + 1]["start"] for i in range(len(chosen) - 1)):
            bad("blocks_not_consecutive", entity=label)
            continue
        weekday, start, end = chosen[0]["weekday"], chosen[0]["start"], chosen[-1]["end"]
        interval = (weekday * DAY + start, weekday * DAY + end)

        teacher = teachers.get(req["teacherId"])
        if teacher is None or not _covered(teacher["windows"], weekday, start, end):
            bad("teacher_unavailable", entity=label, teacherId=req["teacherId"])
        teacher_use[req["teacherId"]].append((interval, label))
        for gid in req["groupIds"]:
            if gid not in groups:
                bad("unknown_group", entity=label, groupId=gid)
            group_use[gid].append((interval, label))

        space = spaces.get(placement.get("spaceId"))
        if space is None:
            bad("unknown_space", entity=label, spaceId=placement.get("spaceId"))
            continue
        space_use[space["id"]].append((interval, label))
        rule = req.get("rule")
        wanted_kind = rule["kind"] if rule else "CLASSROOM"
        if space["kind"] != wanted_kind:
            bad("space_kind", entity=label, spaceId=space["id"], expected=wanted_kind)
        if rule:
            for equipment, quantity in rule["equipment"].items():
                if space["equipment"].get(equipment, 0) < quantity:
                    bad("space_equipment", entity=label, spaceId=space["id"], equipmentId=equipment)
        if any(groups.get(g, {}).get("requiresAccessible") for g in req["groupIds"]) and not space["accessible"]:
            bad("space_not_accessible", entity=label, spaceId=space["id"])
        if not _covered(space["windows"], weekday, start, end):
            bad("space_unavailable", entity=label, spaceId=space["id"])
        taken_seats = 0
        for item in reserved[space["id"]]:
            if item["weekday"] == weekday and _overlap((item["start"], item["end"]), (start, end)):
                if item["seats"] is None:
                    bad("space_reserved", entity=label, spaceId=space["id"])
                else:
                    taken_seats += item["seats"]
        if space["capacity"] - taken_seats < req["occupants"]:
            bad("space_capacity", entity=label, spaceId=space["id"], occupants=req["occupants"], free=space["capacity"] - taken_seats)
        assigned = req.get("assignedSpace")
        if assigned and assigned["locked"] and assigned["valid"] and assigned["spaceId"] != space["id"]:
            bad("locked_space_not_kept", entity=label, expected=assigned["spaceId"])

    for resource, uses, code in (("teacher", teacher_use, "teacher_overlap"), ("group", group_use, "group_overlap"), ("space", space_use, "space_overlap")):
        for key, items in uses.items():
            items.sort()
            for i in range(len(items)):
                for j in range(i + 1, len(items)):
                    if items[j][0][0] >= items[i][0][1]:
                        break
                    bad(code, entity=key, first=items[i][1], second=items[j][1])

    expected = sum(r["sessionsPerWeek"] for r in reqs.values())
    placed = len(seen)
    complete = placed == expected and not snapshot["unscheduled"]
    if require_complete and not complete:
        bad("incomplete", placed=placed, expected=expected, unscheduled=len(snapshot["unscheduled"]))
    warnings = [{"code": "unsupported_exceptions", **snapshot["unsupported"]}] if any(snapshot["unsupported"].values()) else []
    return {"valid": not violations, "complete": complete, "placed": placed, "expected": expected, "violations": violations, "warnings": warnings}
