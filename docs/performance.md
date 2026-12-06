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

## Home page pagination (issue 37)

With the full city data loaded, the home page tried to draw every address in
one page. It now shows 50 addresses per page (`?page=N`, with First, Previous,
Next and Last links) and the total address count.

These are end-to-end times for the whole request (query plus drawing the
page), measured with `curl -w "%{time_total}"`, three runs each on the same
laptop. The median is reported.

| Request | Runs (s) | Median |
|---|---|---:|
| Before: `/` (every address) | 3.49, 3.45, 3.29 | 3.45 s |
| After: `/` (page 1) | 0.39, 0.36, 0.36 | 0.36 s |
| After: `/?page=5000` (deep page) | 0.66, 0.66, 0.67 | 0.66 s |

Page 1 is about 9.5x faster than before, and both pages are under the
one-second target.

**Why most of the remaining time doesn't go away.** The page is sorted by
turnover, so Postgres still has to count the businesses at every address before
it can know which 50 come first. That GROUP BY over all addresses is the
455 ms "home page" query from the table above, and paging doesn't change it.
What paging removes is sending and drawing hundreds of thousands of table rows,
which was most of the old 3.4 seconds.

**Why a deep page is slower than page 1.** For `LIMIT 50` Postgres only has to
keep the best 50 rows while sorting (a top-N heapsort). For page 5000 it has to
keep the first 250,000 rows in order before it can skip them with `OFFSET`, so
the sort does much more work. Deep pages are rare on a home page, so
LIMIT/OFFSET is fine here. If it ever matters, reading the counts from a
materialized `curse_scores` (issue 31) or keyset pagination
(`WHERE (occupancy_count, street, id) < (...)`) would avoid it.

The query also sorts by `a.id` last. Without a unique tie-breaker, addresses
with the same count and street can come back in a different order on each
request, so one could appear on two pages or on none.
