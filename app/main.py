import os
from contextlib import asynccontextmanager

import psycopg
import redis
from fastapi import FastAPI, Response

DATABASE_URL = os.environ["DATABASE_URL"]
REDIS_URL = os.environ.get("REDIS_URL", "redis://redis:6379/0")
APP_VERSION = os.environ.get("APP_VERSION", "dev")

cache = redis.Redis.from_url(REDIS_URL, socket_timeout=2)


def db() -> psycopg.Connection:
    return psycopg.connect(DATABASE_URL, connect_timeout=3)


@asynccontextmanager
async def lifespan(_: FastAPI):
    with db() as conn:
        conn.execute(
            "CREATE TABLE IF NOT EXISTS visits ("
            "id serial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now())"
        )
    yield


app = FastAPI(title="demo-app", version=APP_VERSION, lifespan=lifespan)


@app.get("/")
def index() -> dict:
    with db() as conn:
        conn.execute("INSERT INTO visits DEFAULT VALUES")
        total = conn.execute("SELECT count(*) FROM visits").fetchone()[0]
    hits = cache.incr("hits")
    return {"version": APP_VERSION, "visits_db": total, "hits_cache": hits}


@app.get("/health")
def health(response: Response) -> dict:
    status = {"db": "ok", "redis": "ok"}
    try:
        with db() as conn:
            conn.execute("SELECT 1")
    except Exception:
        status["db"] = "fail"
    try:
        cache.ping()
    except Exception:
        status["redis"] = "fail"
    if "fail" in status.values():
        response.status_code = 503
    return status
