"""Load test for the Flask app (issue #39).

Simulates N users who each request pages back to back for a fixed time:
the home page, a search, the leaderboard, and a random address page. Records
requests per second and p50/p95 response times, overall and per page, and
appends them to docs/load_test/results.csv.

Uses only the Python standard library, so there is nothing extra to install.

Usage (from the repo root, venv active, app running in another terminal with
FLASK_DEBUG=0):
    python db/tests/load_test.py --label no_pool
    python db/tests/load_test.py --label pool --users 1 10 50 100 --duration 60
"""
import argparse
import csv
import random
import statistics
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, ".")
from app.db import get_connection  # noqa: E402

RESULTS_CSV = Path("docs/load_test/results.csv")
SEARCH_TERMS = ["taco", "cafe", "main", "pizza", "dental", "market", "park", "sushi"]


def sample_address_ids(n=2000):
    """Random real address ids, so address pages hit different rows."""
    with get_connection() as conn:
        rows = conn.execute(
            "SELECT id FROM addresses ORDER BY random() LIMIT %s", (n,)
        ).fetchall()
    return [r["id"] for r in rows]


def pick_request(address_ids):
    """One of the four pages, chosen at random. Returns (page name, path)."""
    page = random.choice(["home", "search", "leaderboard", "address"])
    if page == "home":
        return page, "/?page=" + str(random.randint(1, 20))
    if page == "search":
        return page, "/search?q=" + urllib.parse.quote(random.choice(SEARCH_TERMS))
    if page == "leaderboard":
        return page, "/leaderboard"
    return page, f"/address/{random.choice(address_ids)}"


def user(base_url, address_ids, stop_at, results, lock):
    """One simulated user: request pages back to back until time is up."""
    while time.perf_counter() < stop_at:
        page, path = pick_request(address_ids)
        start = time.perf_counter()
        ok = True
        try:
            with urllib.request.urlopen(base_url + path, timeout=30) as resp:
                resp.read()
                ok = resp.status == 200
        except (urllib.error.URLError, OSError):
            ok = False
        elapsed_ms = (time.perf_counter() - start) * 1000
        with lock:
            results.append((page, elapsed_ms, ok))


def percentile(values, pct):
    if not values:
        return None
    if len(values) == 1:
        return values[0]
    return statistics.quantiles(values, n=100, method="inclusive")[pct - 1]


def run_level(base_url, n_users, duration, address_ids):
    results, lock = [], threading.Lock()
    stop_at = time.perf_counter() + duration
    threads = [
        threading.Thread(target=user, args=(base_url, address_ids, stop_at, results, lock))
        for _ in range(n_users)
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return results


def summarize(label, n_users, duration, results):
    """One row for all pages together, plus one per page."""
    rows = []
    for page in ["all", "home", "search", "leaderboard", "address"]:
        subset = [r for r in results if page == "all" or r[0] == page]
        times = [ms for _, ms, ok in subset if ok]
        errors = sum(1 for _, _, ok in subset if not ok)
        rows.append({
            "label": label,
            "users": n_users,
            "page": page,
            "requests": len(subset),
            "errors": errors,
            "req_per_sec": round(len(times) / duration, 1),
            "p50_ms": round(percentile(times, 50), 1) if times else "",
            "p95_ms": round(percentile(times, 95), 1) if times else "",
        })
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--label", required=True, help="name for this run, e.g. no_pool or pool")
    parser.add_argument("--users", type=int, nargs="+", default=[1, 10, 50, 100])
    parser.add_argument("--duration", type=int, default=60, help="seconds per level")
    parser.add_argument("--base-url", default="http://localhost:5001")
    args = parser.parse_args()

    address_ids = sample_address_ids()
    RESULTS_CSV.parent.mkdir(parents=True, exist_ok=True)
    new_file = not RESULTS_CSV.exists()

    with RESULTS_CSV.open("a", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["label", "users", "page", "requests",
                                               "errors", "req_per_sec", "p50_ms", "p95_ms"])
        if new_file:
            writer.writeheader()
        for n in args.users:
            print(f"[{args.label}] {n} users for {args.duration}s ...", flush=True)
            rows = summarize(args.label, n, args.duration,
                             run_level(args.base_url, n, args.duration, address_ids))
            writer.writerows(rows)
            f.flush()
            total = rows[0]
            print(f"    {total['req_per_sec']} req/s, p50 {total['p50_ms']} ms, "
                  f"p95 {total['p95_ms']} ms, {total['errors']} errors")
            time.sleep(5)  # let the server settle between levels
    print(f"Results appended to {RESULTS_CSV}")


if __name__ == "__main__":
    main()
