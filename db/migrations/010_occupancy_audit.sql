-- 010_occupancy_audit.sql
-- Issue #33: keep a record of every hand-made change to occupancies.
--
-- One audit row per changed occupancy, holding the row before and after as
-- JSONB. old_row is NULL for an insert and new_row is NULL for a delete.
--
-- Only 'manual' and 'seed' rows are logged. The city loader deletes and
-- reinserts every 'city' row on each run, which would add hundreds of
-- thousands of audit rows that say nothing.
--
-- occupancy_id has no foreign key, so the history of a deleted occupancy
-- stays in the table.

CREATE TABLE occupancy_audit (
    id           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    occupancy_id INTEGER NOT NULL,
    action       TEXT NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    old_row      JSONB,
    new_row      JSONB,
    changed_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_occupancy_audit_occupancy ON occupancy_audit (occupancy_id);

CREATE FUNCTION log_occupancy_change() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.source IN ('manual', 'seed') THEN
            INSERT INTO occupancy_audit (occupancy_id, action, new_row)
            VALUES (NEW.id, TG_OP, to_jsonb(NEW));
        END IF;
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.source IN ('manual', 'seed') OR OLD.source IN ('manual', 'seed') THEN
            INSERT INTO occupancy_audit (occupancy_id, action, old_row, new_row)
            VALUES (NEW.id, TG_OP, to_jsonb(OLD), to_jsonb(NEW));
        END IF;
    ELSE
        IF OLD.source IN ('manual', 'seed') THEN
            INSERT INTO occupancy_audit (occupancy_id, action, old_row)
            VALUES (OLD.id, TG_OP, to_jsonb(OLD));
        END IF;
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER occupancies_audit
AFTER INSERT OR UPDATE OR DELETE ON occupancies
FOR EACH ROW EXECUTE FUNCTION log_occupancy_change();
