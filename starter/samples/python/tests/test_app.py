from collections.abc import Iterator

import pytest
from fastapi.testclient import TestClient

from app.db import pool
from app.main import app


@pytest.fixture(scope="module")
def client() -> Iterator[TestClient]:
    with TestClient(app) as client:
        with pool.connection() as conn:
            conn.execute("TRUNCATE notes")
        yield client


def test_health_check_passes(client: TestClient) -> None:
    assert client.get("/healthz").status_code == 200


def test_note_is_saved_and_listed(client: TestClient) -> None:
    assert client.post("/notes", json={"text": "hello"}).status_code == 201
    assert [note["text"] for note in client.get("/notes").json()] == ["hello"]


def test_empty_note_is_refused(client: TestClient) -> None:
    assert client.post("/notes", json={"text": ""}).status_code == 422
