-- flat_baseline.sql
-- Issue #34: the same data in one table with no normalization, to measure
-- what the real schema gains. Results are in docs/performance.md.
--
--   docker exec -i cursed_db psql -U cursed -d cursed_storefronts < db/tests/flat_baseline.sql
--
-- flat_occupancies has one row per occupancy and repeats the address,
-- business and category columns on every row. It has no ids from the other
-- tables, so an address is whatever (street, unit, zip) says it is.
-- A vacant address has no occupancy to hang off, so it gets a row with every
-- business column NULL.
--
-- The table is built on the first run and reused after that. Run the file
-- twice: read the sizes from the first run (the rename test at the end leaves
-- dead rows behind, which inflate later sizes) and the timings from the
-- second (warm cache). To rebuild: DROP TABLE flat_occupancies;

CREATE TABLE IF NOT EXISTS flat_occupancies AS
SELECT
    a.street, a.unit, a.city, a.zip, a.lat, a.lng,
    b.name AS business_name,
    b.account_key, b.owner_name, b.ownership_type, b.naics_code,
    c.name AS category_name,
    o.opened_on, o.closed_on, o.source
FROM addresses a
LEFT JOIN occupancies o ON o.address_id = a.id
LEFT JOIN businesses  b ON b.id = o.business_id
LEFT JOIN categories  c ON c.id = b.category_id;

-- The same kinds of index the normalized tables have (006_indexes.sql).
CREATE INDEX IF NOT EXISTS idx_flat_address_opened
    ON flat_occupancies (street, unit, zip, opened_on);
CREATE INDEX IF NOT EXISTS idx_flat_street_trgm
    ON flat_occupancies USING gin (street gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_flat_business_trgm
    ON flat_occupancies USING gin (business_name gin_trgm_ops);

ANALYZE flat_occupancies;

\echo === sizes ===
SELECT 'normalized' AS design,
       pg_size_pretty(SUM(pg_table_size(t))) AS tables,
       pg_size_pretty(SUM(pg_indexes_size(t))) AS indexes,
       pg_size_pretty(SUM(pg_total_relation_size(t))) AS total
FROM unnest(ARRAY['addresses', 'businesses', 'categories', 'occupancies']::regclass[]) AS t
UNION ALL
SELECT 'flat',
       pg_size_pretty(pg_table_size('flat_occupancies')),
       pg_size_pretty(pg_indexes_size('flat_occupancies')),
       pg_size_pretty(pg_total_relation_size('flat_occupancies'));

-- One address with no unit from the middle of the table, used by both
-- address page queries.
SELECT id AS addr_id, street AS addr_street, zip AS addr_zip
FROM addresses
WHERE unit IS NULL
ORDER BY id
OFFSET (SELECT COUNT(*) / 2 FROM addresses WHERE unit IS NULL)
LIMIT 1 \gset

\echo === address page, normalized ===
EXPLAIN (ANALYZE)
SELECT b.name, c.name AS category, o.opened_on, o.closed_on
FROM occupancies o
JOIN businesses b ON b.id = o.business_id
LEFT JOIN categories c ON c.id = b.category_id
WHERE o.address_id = :addr_id
ORDER BY o.opened_on;

\echo === address page, flat ===
EXPLAIN (ANALYZE)
SELECT business_name, category_name, opened_on, closed_on
FROM flat_occupancies
WHERE street = :'addr_street' AND unit IS NULL AND zip = :'addr_zip'
ORDER BY opened_on;

\echo === search, normalized ===
EXPLAIN (ANALYZE)
SELECT a.id, a.street, a.unit, a.zip
FROM addresses a
WHERE a.street ILIKE '%ridge%'
UNION
SELECT a.id, a.street, a.unit, a.zip
FROM addresses a
JOIN occupancies o ON o.address_id = a.id
JOIN businesses  b ON b.id = o.business_id
WHERE b.name ILIKE '%ridge%'
ORDER BY street, unit
LIMIT 50;

\echo === search, flat ===
EXPLAIN (ANALYZE)
SELECT DISTINCT street, unit, zip
FROM flat_occupancies
WHERE street ILIKE '%ridge%' OR business_name ILIKE '%ridge%'
ORDER BY street, unit
LIMIT 50;

\echo === leaderboard, normalized (plain view) ===
EXPLAIN (ANALYZE)
SELECT id, street, unit, zip, occupancy_count, curse_score,
       closures_last_10y AS recent_closures,
       ROUND(avg_lifespan_days / 30.0, 1) AS avg_lifespan_months
FROM curse_scores
WHERE occupancy_count >= 2
ORDER BY curse_score DESC, occupancy_count DESC, avg_lifespan_months ASC NULLS LAST
LIMIT 25;

\echo === leaderboard, flat ===
EXPLAIN (ANALYZE)
WITH stats AS (
    SELECT
        street, unit, zip,
        COUNT(business_name) AS occupancy_count,
        AVG(closed_on - opened_on) FILTER (WHERE closed_on IS NOT NULL)
            AS avg_lifespan_days,
        COUNT(*) FILTER (
            WHERE closed_on >= CURRENT_DATE - INTERVAL '10 years'
              AND closed_on <= CURRENT_DATE
        ) AS closures_last_10y
    FROM flat_occupancies
    GROUP BY street, unit, zip
)
SELECT street, unit, zip, occupancy_count,
       ROUND(
           closures_last_10y * 365.0 / GREATEST(COALESCE(avg_lifespan_days, 365), 30),
           1
       ) AS curse_score,
       closures_last_10y AS recent_closures,
       ROUND(avg_lifespan_days / 30.0, 1) AS avg_lifespan_months
FROM stats
WHERE occupancy_count >= 2
ORDER BY curse_score DESC, occupancy_count DESC, avg_lifespan_months ASC NULLS LAST
LIMIT 25;

-- Update anomaly: rename one category. The UPDATE lines in the output show
-- how many rows each design had to change. Rolled back.
\echo === rename the Restaurant category ===
\timing on
BEGIN;
UPDATE categories SET name = 'Food Service' WHERE name = 'Restaurant';
UPDATE flat_occupancies SET category_name = 'Food Service' WHERE category_name = 'Restaurant';
ROLLBACK;
\timing off
