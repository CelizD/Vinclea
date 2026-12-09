import hmac
import os
from typing import Any

from fastapi import Body, FastAPI, Header, HTTPException

from solver import SOLVER_VERSION, solve
from validator import validate

app = FastAPI(title="VINCLEA Scheduler")
MAX_TIME_LIMIT_S = 300
MAX_WORKERS = 8


@app.get("/health")
def health():
    return {"status": "ok", "service": "scheduler"}


def _authorize(authorization: str | None) -> None:
    """Internal service: the API calls it with a shared bearer token. Without a configured token the service refuses to work."""
    token = os.environ.get("SCHEDULER_TOKEN", "")
    if len(token) < 16:
        raise HTTPException(status_code=503, detail="scheduler token not configured")
    expected = f"Bearer {token}"
    if authorization is None or not hmac.compare_digest(authorization.encode(), expected.encode()):
        raise HTTPException(status_code=401, detail="unauthorized")


def _snapshot(value: Any) -> dict[str, Any]:
    required = ("schemaVersion", "blocks", "groups", "teachers", "spaces", "reserved", "requirements", "unscheduled", "unsupported")
    if not isinstance(value, dict) or value.get("schemaVersion") != 1 or any(key not in value for key in required):
        raise HTTPException(status_code=422, detail="invalid snapshot")
    return value


@app.post("/v1/validate")
def validate_proposal(body: dict[str, Any] = Body(...), authorization: str | None = Header(default=None)):
    _authorize(authorization)
    placements = body.get("placements")
    if not isinstance(placements, list):
        raise HTTPException(status_code=422, detail="invalid placements")
    try:
        return validate(_snapshot(body.get("snapshot")), placements, require_complete=bool(body.get("requireComplete", False)))
    except (KeyError, TypeError) as error:
        raise HTTPException(status_code=422, detail="malformed snapshot or placements") from error


@app.post("/v1/solve")
def solve_snapshot(body: dict[str, Any] = Body(...), authorization: str | None = Header(default=None)):
    """Solves and then validates with the independent validator; the verdict travels with the proposal."""
    _authorize(authorization)
    snapshot = _snapshot(body.get("snapshot"))
    params = body.get("params") or {}
    try:
        limit = min(max(float(params.get("timeLimitSeconds", 10)), 0.0), MAX_TIME_LIMIT_S)
        seed = int(params.get("seed", 0))
        require_complete = bool(params.get("requireComplete", False))
        workers = min(max(int(params.get("workers", 1)), 1), MAX_WORKERS)
    except (TypeError, ValueError) as error:
        raise HTTPException(status_code=422, detail="invalid parameters") from error
    try:
        result = solve(snapshot, time_limit_s=limit, seed=seed, workers=workers, require_complete=require_complete)
        verdict = validate(snapshot, result["placements"])
    except (KeyError, TypeError) as error:
        raise HTTPException(status_code=422, detail="malformed snapshot") from error
    return {"result": result, "validation": verdict, "solverVersion": SOLVER_VERSION}
