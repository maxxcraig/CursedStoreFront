# Performance check (issue 14)

Timings for the queries the app runs most, before and after the indexes in
`db/migrations/006_indexes.sql`. This is the baseline for the Phase 2
experiments.

## Setup

- Postgres 16 in Docker, default settings, on a laptop.
- Fresh database: `python -m db.migrate --seed`, then
  `python db/tests/perf_fake_data.py 200000`. That gives 200,006 addresses,
  550,881 businesses and 550,881 occupancies, about the size of the real city
  dataset (633,317 certificates).
- Queries are in `db/tests/perf_queries.sql`. Each was run with
  `EXPLAIN (ANALYZE, BUFFERS)` twice and the second (warm cache) time is
  reported.

## Results

| Query | Before | After | What changed |
|---|---:|---:|---|
| Address page history (`WHERE address_id = ? ORDER BY opened_on`) | 0.33 ms | 0.05 ms | Index scan on `(address_id, opened_on)`, no sort step |
| Curse view top 25 (leaderboard) | 379 ms | 241 ms | Merge join through the same index instead of a hash join over a full scan |
| Search as currently written (`street ILIKE ... OR b.name ILIKE ...`) | 191 ms | 73 ms | Plan unchanged, trigram indexes not used (see below) |
| Search rewritten as a UNION | 67 ms | 8 ms | Both trigram indexes used |
| Home page (every address with counts) | 460 ms | 455 ms | No change |

## Why each index helps

**`idx_occupancies_address_opened` on `occupancies (address_id, opened_on)`.**
The address page asks for one address's rows in date order. The exclusion
constraint from 003 already has a GiST index that can find the rows, but it
returns them unsorted, so Postgres added a sort. A btree on both columns
hands the rows back already in order. The curse view also joins occupancies
to addresses by `address_id`, and the planner now walks this index in
address order and merge-joins, which is cheaper than hashing all 550k rows.

**`idx_occupancies_business` on `occupancies (business_id)`.** Postgres does
not index foreign keys on its own. This covers the join from businesses back
to occupancies, used by the business half of search and by any future
"where has this business been" page.

**`idx_addresses_street_trgm` and `idx_businesses_name_trgm` (pg_trgm GIN).**
The search page uses `ILIKE '%text%'`. A normal btree can't help when the
pattern starts with a wildcard. pg_trgm indexes every three-letter chunk of
each value, so a substring search becomes an index lookup.

## What the indexes don't fix

**The search query as written can't use the trigram indexes.** It ORs a
condition on `addresses.street` with a condition on `businesses.name` across
a LEFT JOIN. Postgres has to look at every address to evaluate that OR, so
it ignores both indexes. Splitting it into two queries joined with UNION
(street matches, then business name matches) lets each half use its index,
and goes from 67 ms to 8 ms. The search route in `app/routes.py` now does
this, and the leaderboard route reads from `curse_scores` instead of
repeating the math inline.

**The home page and the curse view are whole-table aggregates.** They count
and average every occupancy for every address, then sort. No index can skip
work there. The home page also spills its sort to disk (about 10 MB). The
Phase 2 options are to paginate the home page, or to turn `curse_scores`
into a materialized view refreshed after each data load, so the leaderboard
reads precomputed rows.

## Index sizes

| Index | Size |
|---|---:|
| idx_addresses_street_trgm | 11 MB |
| idx_businesses_name_trgm | 14 MB |
| idx_occupancies_address_opened | 12 MB |
| idx_occupancies_business | 12 MB |

Small next to the tables, and they only slow down inserts, which happen in
one batch when the city data is loaded.

## Materialized curse scores (issue 31)

`db/migrations/008_curse_materialized.sql` stores the rows of `curse_scores`
in `curse_scores_mv`, with a unique index on `id` and an index on
`curse_score DESC`. The leaderboard reads the stored rows. Same 200k-address
database as above, warm cache.

| Query | Plain view | Materialized view |
|---|---:|---:|
| Top 25 by score (`ORDER BY curse_score DESC LIMIT 25`) | 250 ms | 0.08 ms |
| Leaderboard route (two or more tenants, tie-breaks) | 269 ms | 0.10 ms |

The view scans and aggregates all 550k occupancies on every request. The
materialized view walks the score index and stops after 25 rows.

What it costs:

- `REFRESH MATERIALIZED VIEW curse_scores_mv` takes about 400 ms at this size.
  It runs at the end of `db/migrate.py --seed`, `load_city_data.py`,
  `generate_fake_data.py` and `perf_fake_data.py`.
- 27 MB on disk, indexes included.
- The scores are only as fresh as the last refresh. An edit to occupancies
  doesn't reach the leaderboard until the next one.

## Normalized vs flat (issue 34)

`db/tests/flat_baseline.sql` copies the same data into one table,
`flat_occupancies`, with the address, business and category columns repeated
on every row and no ids from the other tables. It gets the same kinds of
index as the real schema: a btree on `(street, unit, zip, opened_on)` and
trigram indexes on `street` and `business_name`. Same 200k-address database,
550,882 flat rows, warm cache.

| | Normalized | Flat |
|---|---:|---:|
| Table size | 74 MB | 60 MB |
| Index size | 142 MB | 67 MB |
| Total (`pg_total_relation_size`) | 216 MB | 127 MB |
| Address page | 0.04 ms | 0.02 ms |
| Search | 5.7 ms | 8.0 ms |
| Leaderboard, computed on the fly | 270 ms | 286 ms |
| Rows changed to rename one category | 1 | 55,051 |
| Time to rename one category | 0.2 ms | 721 ms |

**Size.** The flat table is smaller, which is not what we expected. In this
data every occupancy has its own business, so splitting businesses out saves
nothing, and the only values that really repeat are the ten category names
and the address of a storefront with several tenants. The normalized tables
also pay for three id columns and two foreign keys per occupancy. Most of
the gap is indexes the flat table doesn't have because it enforces nothing:
the GiST index behind the no-overlap constraint (39 MB), three primary keys
(28 MB) and the unique address index (12 MB).

**Reads.** About the same. The flat address page skips two joins. The flat
search and leaderboard are slightly slower because they scan wider rows and
have to group on three text columns instead of one integer. Neither is close
to the materialized view (0.10 ms), which only works because there is one
`addresses` row per storefront to hang a score on.

**Writes.** This is where the flat design loses. Renaming a category is one
row in `categories` and 55,051 rows in `flat_occupancies`, 3,500 times
slower, and any row the UPDATE misses leaves two spellings of the same
category. The same goes for correcting a street name: one row against one
row per tenant.

**What the flat table can't do at all.**

- Stop two businesses overlapping at one address. The exclusion constraint
  compares `address_id`, and the flat table's address is three columns, one
  of them nullable.
- Store a vacant storefront. It has no occupancy, so it only exists as a row
  with every business column NULL.
- Keep an address from being entered twice with different spellings.

So for this project normalization costs about 90 MB at 200k addresses and
buys the constraints and cheap, safe edits. It doesn't buy read speed.

## Home page pagination (issue 37)

The home page now shows 50 addresses per page (`?page=N`) instead of every
address at once. Times are for the whole request with the city data loaded,
measured with `curl`, median of three runs.

| Request | Median |
|---|---:|
| Before: `/` (every address) | 3.45 s |
| After: `/` (page 1) | 0.36 s |
| After: `/?page=5000` | 0.66 s |

Most of the old time went to sending and drawing every row, which paging
removes. Page 5000 is slower than page 1 because `OFFSET` makes Postgres keep
the first 250,000 sorted rows instead of just the top 50. Both are under the
one-second target.

## Load test (issue 39)

`db/tests/load_test.py` simulates 1, 10, 50 and 100 users for 60 seconds
each. Every user requests pages back to back, picking at random between the
home page, a search, the leaderboard and a random address page. City data
loaded (380,774 addresses), Flask with `FLASK_DEBUG=0`, Postgres in Docker on
a laptop. Raw numbers, per page, are in `docs/load_test/results.csv`; the chart
is made by `db/tests/plot_load_test.py`.

![Load test chart](load_test/load_test.png)

We ran it three times, changing one thing each time:

| Users | No pool: req/s · p95 · failed | Pool (10 connections) | Pool + `shm_size: 256mb` |
|---:|---|---|---|
| 1 | 3.0 · 0.58 s · 0% | 3.2 · 0.56 s · 0% | 3.3 · 0.55 s · 0% |
| 10 | 11.2 · 1.9 s · 12% | 12.2 · 1.9 s · 14% | 11.7 · 1.9 s · 0% |
| 50 | 13.8 · 5.0 s · 23% | 12.8 · 5.8 s · 15% | 11.3 · 7.4 s · 0% |
| 100 | 12.3 · 5.9 s · **96%** | 13.2 · 10.8 s · 16% | 12.1 · 13.4 s · 0% |

p95 is over successful requests only, so it flatters runs where many requests
failed fast.

**Where it breaks down.** Throughput stops growing at about 12 requests per
second from 10 users on. After that, extra users just queue: at 100 users a
request waits about 100 ÷ 12 ≈ 8 seconds, which matches the 8.7 s median. The
limit is Postgres doing whole-table work on every request. The home page counts
businesses for all 380k addresses to sort them, and the leaderboard does the
same through the `curse_scores` view. Even the address page, about 0.1 s on its
own, took 11 s at 100 users, because it waits behind those queries for a
connection.

**What the connection pool fixed.** Without it every query opens a new
connection, so 100 users meant 100+ connections opening and closing at once,
on top of the 100 incoming requests. At that level 96% of requests failed,
almost instantly (which is why that run shows over 20,000 requests). The pool
reuses at most 10 connections, and the failures at 100 users went away. It saved about 30 ms per request at 1
user (the cost of opening a connection) but did not raise throughput, because
the queries, not the connections, are the bottleneck.

**The second failure: Docker's shared memory.** With the pool, about half of
home page requests still failed from 10 users up. The Postgres log showed
`could not resize shared memory segment ... No space left on device`. Postgres
splits large aggregates across parallel workers that share memory through
`/dev/shm`, and Docker gives a container only 64 MB of it. Setting
`shm_size: 256mb` in `docker-compose.yml` brought failures to 0% at every level.

**What would raise the ceiling.** Precomputing the per-address counts (the
materialized `curse_scores_mv` from issue 31, and using it for the home page
too) would turn the two slow pages into indexed lookups, which is where the
remaining time goes.

## Scaling experiment (Issue 2-18)

Measured on a MacBook Air (M-series), Postgres 16 in Docker, default settings.
Each timing is the median of 5 warm-cache runs. Chart: `docs/scaling.png`.

| Query | 10k | 50k | 200k | 1M |
|---|---:|---:|---:|---:|
| address_history | 0.3 ms | 0.3 ms | 0.3 ms | 0.3 ms |
| leaderboard_view | 11.8 ms | 55.1 ms | 177.7 ms | 945.1 ms |
| leaderboard_mv | 0.3 ms | 0.2 ms | 0.3 ms | 0.3 ms |
| search | 9.0 ms | 15.0 ms | 4.3 ms | 16.9 ms |
| home_page | 17.4 ms | 109.4 ms | 430.5 ms | 2298.3 ms |

### What grows with the data

**home_page** scales roughly linearly with row count — it aggregates every
occupancy for every address and then sorts the result. At 1M addresses
(~2.75M occupancies) it takes 2.3 seconds, which is too slow for a page
load. The fix is pagination or converting `curse_scores` to a materialized
view so the home page reads precomputed rows instead of re-aggregating
on every request.

**leaderboard_view** (the plain `curse_scores` view) also scales linearly,
reaching 945 ms at 1M rows. It performs the same full-table aggregate as
the home page every time the leaderboard is requested.

### What stays flat

**address_history** is constant at 0.3 ms across all sizes. The btree index
on `occupancies (address_id, opened_on)` turns this into a single index
scan regardless of how large the table grows.

**leaderboard_mv** is constant at ~0.3 ms. The materialized view
(`curse_scores_mv`, added in migration 008) precomputes the scores at load
time and indexes by `curse_score DESC`, so the leaderboard page is just a
small index scan. Refreshing the view after a data load takes roughly the
same time as one `leaderboard_view` query at that size — a one-time cost
rather than a per-request one.

**search** stays under 17 ms even at 1M rows. The trigram GIN indexes on
`addresses.street` and `businesses.name` let each half of the UNION query
use an index, keeping search fast regardless of table size. The variance
across sizes (9 ms → 15 ms → 4 ms → 17 ms) reflects how many rows match
`%ridge%` at each size, not a structural scaling problem.

### Surprising result

The materialized view makes the leaderboard **3,000× faster** at 1M rows
(945 ms → 0.3 ms). At the city dataset size (~200k addresses) it is already
a 600× improvement. This is the single highest-impact change available.
