from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI
from pydantic import BaseModel, Field

from app.db import migrate, pool


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    pool.open(wait=True)
    migrate()
    yield
    pool.close()


app = FastAPI(title="api", lifespan=lifespan)


class NewNote(BaseModel):
    text: str = Field(min_length=1)


class Note(NewNote):
    id: int
    created_at: datetime


# The load balancer's check. It doesn't touch the database, so a database
# problem doesn't make AWS replace every running copy of the service.
@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok"}


@app.get("/notes")
def list_notes() -> list[Note]:
    with pool.connection() as conn:
        rows = conn.execute("SELECT id, text, created_at FROM notes ORDER BY id")
        return [Note(**row) for row in rows]


@app.post("/notes", status_code=201)
def add_note(note: NewNote) -> Note:
    with pool.connection() as conn:
        row = conn.execute(
            "INSERT INTO notes (text) VALUES (%s) RETURNING id, text, created_at",
            [note.text],
        ).fetchone()
    assert row is not None  # noqa: S101 (RETURNING always gives the new row)
    return Note(**row)
