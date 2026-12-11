import atexit
import os
import threading

import psycopg
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from dotenv import load_dotenv

#load settings from .env into environment variables
load_dotenv()

# Connection pool (issue #39). Opening a new Postgres connection for every
# query is slow under load, so the app keeps a few open connections and reuses
# them. Set DB_POOL=0 to go back to one new connection per query (used for the
# load test's "before" run). Scripts still use get_connection() directly.
USE_POOL = os.getenv("DB_POOL", "1") != "0"
POOL_SIZE = int(os.getenv("DB_POOL_SIZE", "10"))

_pool = None
_pool_lock = threading.Lock()


def _settings():
    return dict(
        host=os.getenv("DB_HOST", "localhost"),
        port=os.getenv("DB_PORT", "5432"),
        dbname=os.getenv("DB_NAME"),
        user=os.getenv("DB_USER"),
        password=os.getenv("DB_PASSWORD"),
    )


def get_connection():
    """Open a new connection to Postgres using settings from .env."""
    return psycopg.connect(**_settings(), row_factory=dict_row)


def _get_pool():
    """Create the pool the first time it's needed (not at import, so scripts
    that only use get_connection() never open one)."""
    global _pool
    with _pool_lock:
        if _pool is None:
            _pool = ConnectionPool(
                conninfo=psycopg.conninfo.make_conninfo(**_settings()),
                min_size=2,
                max_size=POOL_SIZE,
                kwargs={"row_factory": dict_row},
                open=True,
            )
            # Close the pool's background threads cleanly when the app stops,
            # instead of the "cannot join thread" error on Ctrl+C.
            atexit.register(_pool.close)
    return _pool


def _connection():
    """A pooled connection if the pool is on, otherwise a new one. Either way,
    leaving the `with` block commits (or rolls back on error)."""
    return _get_pool().connection() if USE_POOL else get_connection()


def query(sql, params=None):
    """Run a SELECT and return all rows as a list of dicts."""
    with _connection() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            return cur.fetchall()


def execute(sql, params=None):
    """Run an INSERT, UPDATE, or DELETE. Commits automatically."""
    with _connection() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
