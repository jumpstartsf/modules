import os
from pathlib import Path

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

# Encryption follows PGSSLMODE: off in .env.example, checked in the Dockerfile.
pool = ConnectionPool(
    kwargs={
        "host": os.environ["DB_HOST"],
        "port": os.environ.get("DB_PORT", "5432"),
        "dbname": os.environ["DB_NAME"],
        "user": os.environ["DB_USER"],
        "password": os.environ["DB_PASSWORD"],
        "row_factory": dict_row,
    },
    open=False,
)

MIGRATIONS = Path(__file__).parent.parent / "migrations"


def migrate() -> None:
    """Run each new file in migrations/, in name order, once.

    The lock makes tasks that start together wait for each other.
    """
    with pool.connection() as conn:
        conn.execute("SELECT pg_advisory_xact_lock(1)")
        conn.execute("CREATE TABLE IF NOT EXISTS migrations (name text PRIMARY KEY)")
        done = {row["name"] for row in conn.execute("SELECT name FROM migrations")}
        for file in sorted(MIGRATIONS.glob("*.sql")):
            if file.name not in done:
                conn.execute(file.read_bytes())
                conn.execute("INSERT INTO migrations (name) VALUES (%s)", [file.name])
