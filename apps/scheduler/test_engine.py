"""F07 engine tests: small cases with known answers, honest statuses and the independent validator."""
import copy

import pytest

from solver import solve
from validator import validate

MON = 1


def block(bid, start, end, weekday=MON, shift="s1"):
    return {"id": bid, "shiftId": shift, "weekday": weekday, "start": start, "end": end}


def space(sid, kind="CLASSROOM", capacity=30, accessible=True, floor=1, equipment=None, windows=None):
    return {"id": sid, "code": sid, "kind": kind, "capacity": capacity, "accessible": accessible, "floorLevel": floor, "equipment": equipment or {},
            "windows": windows if windows is not None else [{"weekday": MON, "start": 0, "end": 1440}]}


def teacher(tid, windows=None):
    return {"id": tid, "code": tid, "windows": windows if windows is not None else [{"weekday": MON, "start": 0, "end": 1440}]}


def group(gid, size=20, accessible=False):
    return {"id": gid, "code": gid, "size": size, "requiresAccessible": accessible}


def req(rid, tid, gids, spw=1, blocks=1, occupants=20, rule=None, assigned=None):
    return {"id": rid, "kind": "single" if len(gids) == 1 else "joint", "jointSessionId": None, "subjectId": "sub", "teacherId": tid, "groupIds": gids,
            "occupants": occupants, "sessionsPerWeek": spw, "blocksPerSession": blocks, "minutesPerBlock": 50, "rule": rule, "assignedSpace": assigned}


def snap(blocks, groups, teachers, spaces, reqs, reserved=None, unscheduled=None, unsupported=None):
    return {"schemaVersion": 1, "tenantId": "t", "campusId": "c", "periodId": "p", "timezone": "UTC", "blocks": blocks, "groups": groups, "teachers": teachers,
            "spaces": spaces, "reserved": reserved or [], "requirements": reqs, "unscheduled": unscheduled or [],
            "unsupported": unsupported or {"calendarExceptions": 0, "teacherExceptions": 0}}


TWO_BLOCKS = [block("b1", 480, 530), block("b2", 530, 580)]


def run(snapshot, **kwargs):
    result = solve(snapshot, time_limit_s=5, **kwargs)
    verdict = validate(snapshot, result["placements"])
    assert verdict["valid"], verdict["violations"]
    return result, verdict


def test_known_solution_is_complete_and_valid():
    snapshot = snap(TWO_BLOCKS, [group("g1"), group("g2")], [teacher("t1"), teacher("t2")], [space("r1")],
                    [req("a", "t1", ["g1"]), req("b", "t2", ["g2"])])
    result, verdict = run(snapshot)
    assert result["solverStatus"] == "optimal" and result["completeness"] == "complete"
    assert verdict["complete"] and verdict["placed"] == 2
    assert {tuple(p["blockIds"]) for p in result["placements"]} == {("b1",), ("b2",)}  # one space: different slots


def test_shared_teacher_with_one_slot_is_partial_and_the_unplaced_one_is_reported_without_a_false_cause():
    snapshot = snap([block("b1", 480, 530)], [group("g1"), group("g2")], [teacher("t1")], [space("r1"), space("r2")],
                    [req("a", "t1", ["g1"]), req("b", "t1", ["g2"])])
    result, verdict = run(snapshot)
    assert result["completeness"] == "partial" and result["solverStatus"] == "optimal"
    assert len(result["placements"]) == 1 and len(result["unplaced"]) == 1
    assert result["unplaced"][0]["reason"] == "not_placed_in_best_solution" and result["unplaced"][0]["detail"]["provenMaximum"] is True
    assert not verdict["complete"]


def test_demanding_a_complete_solution_that_cannot_exist_is_proved_infeasible():
    snapshot = snap([block("b1", 480, 530)], [group("g1"), group("g2")], [teacher("t1")], [space("r1"), space("r2")],
                    [req("a", "t1", ["g1"]), req("b", "t1", ["g2"])])
    result = solve(snapshot, time_limit_s=5, require_complete=True)
    assert result["solverStatus"] == "infeasible" and result["completeness"] == "none" and result["placements"] == []


def test_a_requirement_without_candidates_is_reported_with_the_filters_that_removed_them():
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1", windows=[])], [space("r1")], [req("a", "t1", ["g1"], spw=2)])
    result = solve(snapshot, time_limit_s=5)
    assert result["completeness"] == "none" and len(result["unplaced"]) == 2
    assert result["unplaced"][0]["reason"] == "no_candidates" and result["unplaced"][0]["detail"]["teacher_unavailable"] == 2
    assert solve(snapshot, time_limit_s=5, require_complete=True)["solverStatus"] == "infeasible"


def test_consecutive_blocks_need_adjacent_blocks_without_a_gap():
    gap = [block("b1", 480, 530), block("b2", 540, 590)]
    snapshot = snap(gap, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"], blocks=2)])
    assert solve(snapshot, time_limit_s=5)["unplaced"][0]["reason"] == "no_candidates"
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"], blocks=2)])
    result, _ = run(snapshot)
    assert result["placements"][0]["blockIds"] == ["b1", "b2"]


def test_accessibility_is_a_hard_rule_not_a_preference():
    snapshot = snap(TWO_BLOCKS, [group("g1", accessible=True)], [teacher("t1")], [space("up", accessible=False)], [req("a", "t1", ["g1"])])
    assert solve(snapshot, time_limit_s=5)["unplaced"][0]["reason"] == "no_candidates"
    snapshot["spaces"].append(space("down", accessible=True, floor=0))
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "down"


def test_capacity_kind_and_equipment_filter_spaces():
    rule = {"kind": "LABORATORY", "preferredFloor": None, "equipment": {"pc": 25}}
    spaces = [space("room", capacity=60), space("lab-small", kind="LABORATORY", capacity=10, equipment={"pc": 25}),
              space("lab-nopc", kind="LABORATORY", capacity=40), space("lab", kind="LABORATORY", capacity=40, equipment={"pc": 30})]
    snapshot = snap(TWO_BLOCKS, [group("g1", 25)], [teacher("t1")], spaces, [req("a", "t1", ["g1"], occupants=25, rule=rule)])
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "lab"


def test_full_reservations_remove_the_slot_and_partial_ones_reduce_the_seats():
    reserved = [{"spaceId": "r1", "weekday": MON, "start": 480, "end": 530, "seats": None}]
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"])], reserved=reserved)
    result, _ = run(snapshot)
    assert result["placements"][0]["blockIds"] == ["b2"]
    partial = [{"spaceId": "r1", "weekday": MON, "start": 480, "end": 580, "seats": 15}]
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1", capacity=30)], [req("a", "t1", ["g1"], occupants=20)], reserved=partial)
    assert solve(snapshot, time_limit_s=5)["unplaced"][0]["reason"] == "no_candidates"


def test_a_locked_valid_space_is_kept_and_an_invalid_one_is_not_forced():
    spaces = [space("a-room", floor=0), space("z-room", floor=1)]
    locked = {"spaceId": "z-room", "locked": True, "valid": True}
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], spaces, [req("a", "t1", ["g1"], rule={"kind": "CLASSROOM", "preferredFloor": 0, "equipment": {}}, assigned=locked)])
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "z-room"  # the lock wins over the floor preference
    snapshot["requirements"][0]["assignedSpace"] = {"spaceId": "z-room", "locked": True, "valid": False}
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "a-room"


def test_preferences_only_choose_among_valid_solutions():
    rule = {"kind": "CLASSROOM", "preferredFloor": 2, "equipment": {}}
    spaces = [space("low", floor=0), space("high", floor=2)]
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], spaces, [req("a", "t1", ["g1"], rule=rule)])
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "high" and result["score"]["penalties"].get("preferredFloor", 0) == 0
    snapshot["spaces"] = [space("low", floor=0)]
    result, _ = run(snapshot)
    assert result["placements"][0]["spaceId"] == "low" and result["score"]["penalties"]["preferredFloor"] == 1


def test_joint_session_occupies_every_group_once_and_sums_occupants():
    snapshot = snap([block("b1", 480, 530)], [group("g1", 20), group("g2", 25)], [teacher("t1")], [space("big", capacity=50)],
                    [req("j", "t1", ["g1", "g2"], occupants=45)])
    result, verdict = run(snapshot)
    assert len(result["placements"]) == 1 and verdict["complete"]
    snapshot["spaces"] = [space("small", capacity=40)]
    assert solve(snapshot, time_limit_s=5)["unplaced"][0]["reason"] == "no_candidates"
    # A group of the joint session cannot also take another session in the same slot.
    snapshot = snap([block("b1", 480, 530)], [group("g1", 20), group("g2", 25)], [teacher("t1"), teacher("t2")], [space("big", capacity=50), space("other", capacity=50)],
                    [req("j", "t1", ["g1", "g2"], occupants=45), req("s", "t2", ["g1"])])
    assert len(solve(snapshot, time_limit_s=5)["placements"]) == 1


def test_unscheduled_data_keeps_the_result_from_being_complete():
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"])], unscheduled=[{"groupId": "g2", "subjectId": "x", "reason": "unassigned"}])
    result, verdict = run(snapshot)
    assert result["completeness"] == "partial" and not verdict["complete"]


def test_a_search_that_ends_without_proof_is_never_reported_as_infeasible():
    snapshot = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"])])
    result = solve(snapshot, time_limit_s=0.0)
    assert result["solverStatus"] in ("unknown", "feasible", "optimal")
    if result["solverStatus"] == "unknown":
        assert result["completeness"] == "none" and "not a proof of infeasibility" in result["unplaced"][0]["detail"]["note"]


def test_same_input_and_seed_give_the_same_single_threaded_result():
    snapshot = snap(TWO_BLOCKS * 1, [group("g1"), group("g2")], [teacher("t1"), teacher("t2")], [space("r1"), space("r2")], [req("a", "t1", ["g1"]), req("b", "t2", ["g2"])])
    assert solve(snapshot, seed=7)["placements"] == solve(snapshot, seed=7)["placements"]


# ---- Independent validator: each rule is caught on its own ----------------------------------------------------------------------
BASE = snap(TWO_BLOCKS + [block("b3", 600, 650)], [group("g1"), group("g2", accessible=True)], [teacher("t1", windows=[{"weekday": MON, "start": 480, "end": 600}]), teacher("t2")],
            [space("r1"), space("r2"), space("lab", kind="LABORATORY", capacity=10, accessible=False, windows=[{"weekday": MON, "start": 480, "end": 580}])],
            [req("a", "t1", ["g1"]), req("b", "t2", ["g2"]), req("c", "t2", ["g1"], blocks=2)],
            reserved=[{"spaceId": "r2", "weekday": MON, "start": 530, "end": 580, "seats": None}])


def place(rid, blocks, spaceid, occurrence=0):
    return {"requirementId": rid, "occurrence": occurrence, "blockIds": blocks, "spaceId": spaceid}


@pytest.mark.parametrize("placements,code", [
    ([place("zzz", ["b1"], "r1")], "unknown_requirement"),
    ([place("a", ["b1"], "r1", occurrence=3)], "occurrence_out_of_range"),
    ([place("a", ["b1"], "r1"), place("a", ["b1"], "r1")], "duplicate_placement"),
    ([place("a", ["nope"], "r1")], "blocks_invalid"),
    ([place("c", ["b1"], "r1")], "blocks_invalid"),
    ([place("c", ["b1", "b3"], "r1")], "blocks_not_consecutive"),
    ([place("a", ["b3"], "r1")], "teacher_unavailable"),
    ([place("a", ["b1"], "ghost")], "unknown_space"),
    ([place("a", ["b1"], "lab")], "space_kind"),
    ([place("b", ["b1"], "lab")], "space_kind"),
    ([place("a", ["b1"], "r2"), place("b", ["b2"], "r2")], "space_reserved"),
    ([place("a", ["b1"], "r1"), place("c", ["b1", "b2"], "r2")], "group_overlap"),
    ([place("a", ["b1"], "r1"), place("b", ["b1"], "r1")], "space_overlap"),
    ([place("b", ["b1"], "r1"), place("c", ["b1", "b2"], "r2")], "teacher_overlap"),
])
def test_validator_catches_each_hard_rule(placements, code):
    verdict = validate(BASE, placements)
    assert not verdict["valid"] and code in {v["code"] for v in verdict["violations"]}


def test_validator_accepts_adjacency_and_reports_missing_pieces_honestly():
    verdict = validate(BASE, [place("a", ["b1"], "r1"), place("b", ["b2"], "r1")])
    assert verdict["valid"] and not verdict["complete"] and verdict["placed"] == 2 and verdict["expected"] == 3
    assert not validate(BASE, [], require_complete=True)["valid"]


def test_validator_checks_accessibility_capacity_equipment_windows_and_locks():
    snapshot = copy.deepcopy(BASE)
    snapshot["spaces"][0]["accessible"] = False
    assert "space_not_accessible" in {v["code"] for v in validate(snapshot, [place("b", ["b1"], "r1")])["violations"]}
    snapshot = copy.deepcopy(BASE)
    snapshot["spaces"][0]["capacity"] = 5
    assert "space_capacity" in {v["code"] for v in validate(snapshot, [place("a", ["b1"], "r1")])["violations"]}
    snapshot = copy.deepcopy(BASE)
    snapshot["requirements"][0]["rule"] = {"kind": "CLASSROOM", "preferredFloor": None, "equipment": {"pc": 5}}
    assert "space_equipment" in {v["code"] for v in validate(snapshot, [place("a", ["b1"], "r1")])["violations"]}
    snapshot = copy.deepcopy(BASE)
    snapshot["spaces"][0]["windows"] = [{"weekday": MON, "start": 540, "end": 700}]
    assert "space_unavailable" in {v["code"] for v in validate(snapshot, [place("a", ["b1"], "r1")])["violations"]}
    snapshot = copy.deepcopy(BASE)
    snapshot["requirements"][0]["assignedSpace"] = {"spaceId": "r2", "locked": True, "valid": True}
    assert "locked_space_not_kept" in {v["code"] for v in validate(snapshot, [place("a", ["b1"], "r1")])["violations"]}
    snapshot["requirements"][0]["assignedSpace"] = {"spaceId": "r2", "locked": True, "valid": False}
    assert validate(snapshot, [place("a", ["b1"], "r1")])["valid"]


def test_validator_warns_when_exceptions_were_not_resolved():
    snapshot = copy.deepcopy(BASE)
    snapshot["unsupported"] = {"calendarExceptions": 2, "teacherExceptions": 0}
    assert validate(snapshot, [])["warnings"][0]["code"] == "unsupported_exceptions"


# ---- HTTP service -------------------------------------------------------------------------------------------------------------
from fastapi.testclient import TestClient  # noqa: E402

import main  # noqa: E402

client = TestClient(main.app)
GOOD = snap(TWO_BLOCKS, [group("g1")], [teacher("t1")], [space("r1")], [req("a", "t1", ["g1"])])


def test_service_refuses_work_without_a_configured_token(monkeypatch):
    monkeypatch.delenv("SCHEDULER_TOKEN", raising=False)
    assert client.post("/v1/solve", json={"snapshot": GOOD}, headers={"authorization": "Bearer x" * 10}).status_code == 503


def test_service_checks_the_bearer_token_and_the_input(monkeypatch):
    monkeypatch.setenv("SCHEDULER_TOKEN", "unit-test-token-0123456789")
    ok = {"authorization": "Bearer unit-test-token-0123456789"}
    assert client.post("/v1/solve", json={"snapshot": GOOD}).status_code == 401
    assert client.post("/v1/solve", json={"snapshot": GOOD}, headers={"authorization": "Bearer nope"}).status_code == 401
    assert client.post("/v1/solve", json={"snapshot": {"schemaVersion": 2}}, headers=ok).status_code == 422
    assert client.post("/v1/solve", json={"snapshot": GOOD, "params": {"seed": "x"}}, headers=ok).status_code == 422
    assert client.post("/v1/validate", json={"snapshot": GOOD, "placements": "x"}, headers=ok).status_code == 422
    broken = {**GOOD, "requirements": [{"id": "x"}]}
    assert client.post("/v1/solve", json={"snapshot": broken}, headers=ok).status_code == 422


def test_service_solves_and_ships_the_validator_verdict(monkeypatch):
    monkeypatch.setenv("SCHEDULER_TOKEN", "unit-test-token-0123456789")
    ok = {"authorization": "Bearer unit-test-token-0123456789"}
    body = client.post("/v1/solve", json={"snapshot": GOOD, "params": {"timeLimitSeconds": 5, "seed": 3, "requireComplete": True}}, headers=ok).json()
    assert body["result"]["completeness"] == "complete" and body["validation"]["valid"] and body["solverVersion"]
    checked = client.post("/v1/validate", json={"snapshot": GOOD, "placements": [{"requirementId": "a", "occurrence": 0, "blockIds": ["b1"], "spaceId": "ghost"}]}, headers=ok).json()
    assert not checked["valid"]


# ---- constructive path (instance too large for the exact model) ---------------------------------------------------------------
import solver as solver_module  # noqa: E402


def test_too_large_instances_get_a_valid_constructive_answer_never_labelled_optimal(monkeypatch):
    monkeypatch.setattr(solver_module, "MAX_MODEL_SIZE", 0)
    snapshot = snap(TWO_BLOCKS, [group("g1"), group("g2")], [teacher("t1"), teacher("t2")], [space("r1")], [req("a", "t1", ["g1"]), req("b", "t2", ["g2"])])
    result, verdict = run(snapshot)
    assert result["solverStatus"] == "feasible" and result["stats"]["engine"] == "constructive" and result["completeness"] == "complete" and verdict["complete"]


def test_constructive_answer_respects_hard_rules_and_reports_what_it_could_not_place(monkeypatch):
    monkeypatch.setattr(solver_module, "MAX_MODEL_SIZE", 0)
    snapshot = snap([block("b1", 480, 530)], [group("g1"), group("g2")], [teacher("t1")], [space("r1"), space("r2")], [req("a", "t1", ["g1"]), req("b", "t1", ["g2"])])
    result, verdict = run(snapshot)  # the teacher cannot be in two places: exactly one session is placed
    assert result["completeness"] == "partial" and len(result["placements"]) == 1 and len(result["unplaced"]) == 1
    assert result["unplaced"][0]["detail"]["provenMaximum"] is False


def test_constructive_engine_never_claims_infeasibility_when_a_complete_schedule_is_demanded(monkeypatch):
    monkeypatch.setattr(solver_module, "MAX_MODEL_SIZE", 0)
    snapshot = snap([block("b1", 480, 530)], [group("g1"), group("g2")], [teacher("t1")], [space("r1"), space("r2")], [req("a", "t1", ["g1"]), req("b", "t1", ["g2"])])
    result = solve(snapshot, time_limit_s=5, require_complete=True)
    assert result["solverStatus"] == "unknown" and result["completeness"] == "none" and result["placements"] == []
    assert all(item["reason"] == "no_solution_found" for item in result["unplaced"])
