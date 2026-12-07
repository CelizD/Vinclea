from fastapi import FastAPI
app = FastAPI(title="VINCLEA Scheduler")
@app.get("/health")
def health():
    return {"status": "ok", "service": "scheduler"}

