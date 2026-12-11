"""
Scaling experiment: query time vs database size.

For each size in SIZES:
  1. Truncate addresses, businesses, occupancies and restart sequences
  2. Fill with perf_fake_data.py
  3. Refresh curse_scores_mv, run ANALYZE
  4. Time each query: 1 warmup run + 5 timed runs, record median

Usage (from repo root, venv active, migrations applied):
    python db/tests/scaling.py

Output: docs/scaling.csv, docs/scaling.png
Expected runtime: ~20–40 minutes (1M row step dominates).
"""
import csv
import statistics
import subprocess
import sys
import time
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT_ROOT))

from app.db import get_connection  # noqa: E402

SIZES = [10_000, 50_000, 200_000, 1_000_000]
N_WARMUP = 1
N_TIMED = 5

QUERIES = {
    "address_history": (
        """
        SELECT b.name, c.name AS category, o.opened_on, o.closed_on
        FROM occupancies o
        JOIN businesses b ON b.id = o.business_id
        LEFT JOIN categories c ON c.id = b.category_id
        WHERE o.address_id = %(addr_id)s
        ORDER BY o.opened_on
        """,
        lambda conn: {"addr_id": conn.execute(
            "SELECT id FROM addresses ORDER BY id OFFSET (SELECT COUNT(*)/2 FROM addresses) LIMIT 1"
        ).fetchone()["id"]},
    ),
    "leaderboard_view": (
        "SELECT * FROM curse_scores ORDER BY curse_score DESC LIMIT 25",
        lambda conn: {},
    ),
    "leaderboard_mv": (
        "SELECT * FROM curse_scores_mv ORDER BY curse_score DESC LIMIT 25",
        lambda conn: {},
    ),
    "search": (
        """
        SELECT a.id, a.street, a.unit, a.zip
        FROM addresses a
        WHERE a.street ILIKE %(pattern)s
        UNION
        SELECT a.id, a.street, a.unit, a.zip
        FROM addresses a
        JOIN occupancies o ON o.address_id = a.id
        JOIN businesses b ON b.id = o.business_id
        WHERE b.name ILIKE %(pattern)s
        ORDER BY street, unit
        LIMIT 50
        """,
        lambda conn: {"pattern": "%ridge%"},
    ),
    "home_page": (
        """
        SELECT a.id, a.street, a.unit, a.zip,
               COUNT(o.id) AS occupancy_count,
               MAX(b.name) FILTER (WHERE o.closed_on IS NULL) AS current_business
        FROM addresses a
        LEFT JOIN occupancies o ON o.address_id = a.id
        LEFT JOIN businesses b ON b.id = o.business_id
        GROUP BY a.id
        ORDER BY occupancy_count DESC, a.street
        """,
        lambda conn: {},
    ),
}


def reset_and_fill(n: int) -> None:
    with get_connection() as conn:
        conn.execute("TRUNCATE addresses, businesses, occupancies RESTART IDENTITY CASCADE")
    print(f"  filling {n:,} addresses...", flush=True)
    subprocess.run(
        [sys.executable, "db/tests/perf_fake_data.py", str(n)],
        cwd=PROJECT_ROOT,
        check=True,
    )
    with get_connection() as conn:
        conn.execute("REFRESH MATERIALIZED VIEW curse_scores_mv")
        conn.execute("ANALYZE")
    print("  ANALYZE done", flush=True)


def time_query(conn, sql: str, params: dict) -> float:
    start = time.perf_counter()
    conn.execute(sql, params or None)
    return (time.perf_counter() - start) * 1000


def run_queries(conn) -> dict[str, float]:
    results = {}
    for name, (sql, build_params) in QUERIES.items():
        params = build_params(conn)
        times = [time_query(conn, sql, params) for _ in range(N_WARMUP + N_TIMED)]
        median_ms = statistics.median(times[N_WARMUP:])
        print(f"    {name}: {median_ms:.1f} ms", flush=True)
        results[name] = round(median_ms, 2)
    return results


def main() -> None:
    rows = []
    for n in SIZES:
        print(f"\n=== {n:,} addresses ===", flush=True)
        reset_and_fill(n)
        with get_connection() as conn:
            timings = run_queries(conn)
        for query_name, ms in timings.items():
            rows.append({"n_addresses": n, "query": query_name, "median_ms": ms})

    csv_path = PROJECT_ROOT / "docs" / "scaling.csv"
    with open(csv_path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["n_addresses", "query", "median_ms"])
        writer.writeheader()
        writer.writerows(rows)
    print(f"\nSaved {csv_path}")

    try:
        import matplotlib.pyplot as plt

        query_names = list(QUERIES.keys())
        fig, ax = plt.subplots(figsize=(10, 6))
        for qname in query_names:
            times = [r["median_ms"] for r in rows if r["query"] == qname]
            ax.plot(SIZES, times, marker="o", label=qname)
        ax.set_xscale("log")
        ax.set_yscale("log")
        ax.set_xlabel("Number of addresses")
        ax.set_ylabel("Median query time (ms)")
        ax.set_title("Query time vs database size")
        ax.legend()
        ax.grid(True, which="both", alpha=0.3)
        png_path = PROJECT_ROOT / "docs" / "scaling.png"
        fig.savefig(png_path, dpi=150, bbox_inches="tight")
        print(f"Saved {png_path}")
    except ImportError:
        print("matplotlib not installed — run: pip install matplotlib")


if __name__ == "__main__":
    main()
