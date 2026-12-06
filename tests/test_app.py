# Integration tests: run against real PostgreSQL and Redis
# (service containers in CI, see .github/workflows and .gitlab-ci.yml).
from fastapi.testclient import TestClient

from app.main import app


def test_health_ok():
    with TestClient(app) as client:
        response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"db": "ok", "redis": "ok"}


def test_index_counts_visits():
    with TestClient(app) as client:
        first = client.get("/").json()
        second = client.get("/").json()
    assert second["visits_db"] == first["visits_db"] + 1
    assert second["hits_cache"] == first["hits_cache"] + 1
