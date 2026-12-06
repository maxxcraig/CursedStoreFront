"""Chart for the load test (issue #39): requests per second, p95 response time
and error rate vs. number of users, one line per run label (e.g. no_pool vs pool).

Usage (needs matplotlib: pip install matplotlib):
    python db/tests/plot_load_test.py
Reads docs/load_test/results.csv and writes docs/load_test/load_test.png.
"""
import csv
from collections import defaultdict
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

RESULTS_CSV = Path("docs/load_test/results.csv")
CHART = Path("docs/load_test/load_test.png")

series = defaultdict(list)  # label -> [(users, req/s, p95, error %)]
with RESULTS_CSV.open() as f:
    for row in csv.DictReader(f):
        if row["page"] == "all" and row["p95_ms"]:
            series[row["label"]].append(
                (int(row["users"]), float(row["req_per_sec"]), float(row["p95_ms"]),
                 100 * int(row["errors"]) / max(int(row["requests"]), 1)))

fig, (ax1, ax2, ax3) = plt.subplots(1, 3, figsize=(15, 4.2))
for label, points in series.items():
    points.sort()
    users = [p[0] for p in points]
    ax1.plot(users, [p[1] for p in points], marker="o", label=label)
    ax2.plot(users, [p[2] for p in points], marker="o", label=label)
    ax3.plot(users, [p[3] for p in points], marker="o", label=label)

ax1.set_title("Throughput")
ax1.set_xlabel("Concurrent users")
ax1.set_ylabel("Requests per second")
ax2.set_title("p95 response time (successful requests)")
ax2.set_xlabel("Concurrent users")
ax2.set_ylabel("Milliseconds")
ax3.set_title("Failed requests")
ax3.set_xlabel("Concurrent users")
ax3.set_ylabel("% of requests")
for ax in (ax1, ax2, ax3):
    ax.grid(alpha=0.3)
    ax.legend()
fig.suptitle("Cursed Storefronts load test (city data loaded)")
fig.tight_layout()
CHART.parent.mkdir(parents=True, exist_ok=True)
fig.savefig(CHART, dpi=150)
print(f"Saved {CHART}")
