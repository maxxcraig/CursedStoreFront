\echo === address history (address page) ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.name, c.name AS category, o.opened_on, o.closed_on
FROM occupancies o
JOIN businesses b ON b.id = o.business_id
LEFT JOIN categories c ON c.id = b.category_id
WHERE o.address_id = 25000
ORDER BY o.opened_on;

\echo === curse view top 25 (leaderboard) ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM curse_scores ORDER BY curse_score DESC LIMIT 25;

\echo === materialized curse scores top 25 ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM curse_scores_mv ORDER BY curse_score DESC LIMIT 25;

\echo === leaderboard route, plain view ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, street, unit, zip, occupancy_count, curse_score,
       closures_last_10y AS recent_closures,
       ROUND(avg_lifespan_days / 30.0, 1) AS avg_lifespan_months
FROM curse_scores
WHERE occupancy_count >= 2
ORDER BY curse_score DESC, occupancy_count DESC, avg_lifespan_months ASC NULLS LAST
LIMIT 25;

\echo === leaderboard route, materialized view ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, street, unit, zip, occupancy_count, curse_score,
       closures_last_10y AS recent_closures,
       ROUND(avg_lifespan_days / 30.0, 1) AS avg_lifespan_months
FROM curse_scores_mv
WHERE occupancy_count >= 2
ORDER BY curse_score DESC, occupancy_count DESC, avg_lifespan_months ASC NULLS LAST
LIMIT 25;

\echo === search by street or business name ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT DISTINCT a.id, a.street, a.unit, a.zip
FROM addresses a
LEFT JOIN occupancies o ON o.address_id = a.id
LEFT JOIN businesses  b ON b.id = o.business_id
WHERE a.street ILIKE '%ridge%' OR b.name ILIKE '%ridge%'
ORDER BY a.street, a.unit
LIMIT 50;

\echo === home page (all addresses with counts) ===
EXPLAIN (ANALYZE, BUFFERS)
SELECT a.id, a.street, a.unit, a.zip,
       COUNT(o.id) AS occupancy_count,
       MAX(b.name) FILTER (WHERE o.closed_on IS NULL) AS current_business
FROM addresses a
LEFT JOIN occupancies o ON o.address_id = a.id
LEFT JOIN businesses  b ON b.id = o.business_id
GROUP BY a.id
ORDER BY occupancy_count DESC, a.street;
