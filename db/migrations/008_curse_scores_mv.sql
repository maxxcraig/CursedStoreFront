-- 008_curse_scores_mv.sql
-- Materialized view version of curse_scores for faster leaderboard reads.
-- Refresh after each data load: REFRESH MATERIALIZED VIEW curse_scores_mv;

CREATE MATERIALIZED VIEW curse_scores_mv AS
SELECT * FROM curse_scores;

CREATE INDEX ON curse_scores_mv (curse_score DESC);
