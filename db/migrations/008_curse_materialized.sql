-- 008_curse_materialized.sql
-- Issue #31: compute the curse scores once per data load instead of on every
-- leaderboard request (241 ms at 200k addresses, see docs/performance.md).
--
-- curse_scores_mv stores the rows of the curse_scores view. The plain view
-- stays, so the two can be timed against each other and so there is one
-- definition of the score.
--
-- The view also gets a fix: closures_last_10y now ignores close dates in the
-- future, which the city data has for certificates that haven't expired yet.
--
-- The stored rows go stale. Anything that changes addresses or occupancies
-- has to run REFRESH MATERIALIZED VIEW curse_scores_mv afterwards. The
-- loaders and db/migrate.py --seed do this.

CREATE OR REPLACE VIEW curse_scores AS
WITH stats AS (
    SELECT
        a.id AS address_id,
        COUNT(o.id) AS occupancy_count,
        AVG(o.closed_on - o.opened_on) FILTER (WHERE o.closed_on IS NOT NULL)
            AS avg_lifespan_days,
        COUNT(o.id) FILTER (
            WHERE o.closed_on >= CURRENT_DATE - INTERVAL '10 years'
              AND o.closed_on <= CURRENT_DATE
        ) AS closures_last_10y
    FROM addresses a
    LEFT JOIN occupancies o ON o.address_id = a.id
    GROUP BY a.id
)
SELECT
    a.id,
    a.street,
    a.unit,
    a.zip,
    s.occupancy_count,
    ROUND(s.avg_lifespan_days) AS avg_lifespan_days,
    s.closures_last_10y,
    ROUND(
        s.closures_last_10y * 365.0 / GREATEST(COALESCE(s.avg_lifespan_days, 365), 30),
        1
    ) AS curse_score
FROM addresses a
JOIN stats s ON s.address_id = a.id;

CREATE MATERIALIZED VIEW curse_scores_mv AS
SELECT * FROM curse_scores;

-- The unique index is what allows REFRESH ... CONCURRENTLY later on.
CREATE UNIQUE INDEX idx_curse_scores_mv_id ON curse_scores_mv (id);
CREATE INDEX idx_curse_scores_mv_score ON curse_scores_mv (curse_score DESC);
