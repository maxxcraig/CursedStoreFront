-- test_occupancy_functions.sql
-- Tests add_occupancy and close_occupancy from 009_occupancy_functions.sql,
-- and the audit trigger from 010_occupancy_audit.sql.
-- Run after the migrations and seed.sql:
--   docker exec -i cursed_db psql -U cursed -d cursed_storefronts < db/tests/test_occupancy_functions.sql
-- Everything runs in one transaction that is rolled back at the end.
-- 77 Harbor View Dr is vacant in the seed data, so it is used for new rows.

BEGIN;

-- Case 1: add_occupancy creates the category, the business and a manual row.
DO $$
DECLARE
    v_id  INTEGER;
    v_row RECORD;
BEGIN
    SELECT add_occupancy(a.id, 'Test Kite Shop', 'Test Category', '2020-01-01')
    INTO v_id
    FROM addresses a WHERE a.street = '77 Harbor View Dr';

    SELECT o.source, o.closed_on, b.name AS business, c.name AS category
    INTO v_row
    FROM occupancies o
    JOIN businesses b ON b.id = o.business_id
    JOIN categories c ON c.id = b.category_id
    WHERE o.id = v_id;

    IF v_row.source = 'manual' AND v_row.closed_on IS NULL
       AND v_row.business = 'Test Kite Shop' AND v_row.category = 'Test Category' THEN
        RAISE NOTICE 'PASS case 1: add_occupancy created a manual occupancy';
    ELSE
        RAISE NOTICE 'FAIL case 1: add_occupancy row is wrong: %', v_row;
    END IF;
END $$;

-- Case 2: an existing business and category are reused, not duplicated.
DO $$
DECLARE
    v_businesses INTEGER;
    v_categories INTEGER;
BEGIN
    PERFORM add_occupancy(a.id, 'Marina Dental', 'Healthcare', '2010-01-01', '2012-01-01')
    FROM addresses a WHERE a.street = '77 Harbor View Dr';

    SELECT COUNT(*) INTO v_businesses FROM businesses WHERE name = 'Marina Dental';
    SELECT COUNT(*) INTO v_categories FROM categories WHERE name = 'Healthcare';

    IF v_businesses = 1 AND v_categories = 1 THEN
        RAISE NOTICE 'PASS case 2: existing business and category reused';
    ELSE
        RAISE NOTICE 'FAIL case 2: % businesses, % categories', v_businesses, v_categories;
    END IF;
END $$;

-- Case 3: the no-overlap error passes through add_occupancy.
-- Night Owl Arcade is still open at 100 Seabreeze Ave.
DO $$
BEGIN
    PERFORM add_occupancy(a.id, 'Test Kite Shop', 'Test Category', '2025-01-01')
    FROM addresses a WHERE a.street = '100 Seabreeze Ave';
    RAISE NOTICE 'FAIL case 3: overlapping occupancy was allowed';
EXCEPTION
    WHEN exclusion_violation THEN
        RAISE NOTICE 'PASS case 3: overlap error passed through';
END $$;

-- Case 4: close_occupancy sets the close date.
DO $$
DECLARE
    v_id     INTEGER;
    v_closed DATE;
BEGIN
    SELECT o.id INTO v_id
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.name = 'Test Kite Shop';

    PERFORM close_occupancy(v_id, '2021-06-30');
    SELECT closed_on INTO v_closed FROM occupancies WHERE id = v_id;

    IF v_closed = '2021-06-30' THEN
        RAISE NOTICE 'PASS case 4: close_occupancy set the close date';
    ELSE
        RAISE NOTICE 'FAIL case 4: closed_on is %', v_closed;
    END IF;
END $$;

-- Case 5: closing it a second time is an error.
DO $$
DECLARE
    v_id INTEGER;
BEGIN
    SELECT o.id INTO v_id
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.name = 'Test Kite Shop';

    PERFORM close_occupancy(v_id, '2022-01-01');
    RAISE NOTICE 'FAIL case 5: closing twice was allowed';
EXCEPTION
    WHEN raise_exception THEN
        RAISE NOTICE 'PASS case 5: closing twice raised an error';
END $$;

-- Case 6: a close date before the open date is rejected by the date check.
DO $$
DECLARE
    v_id INTEGER;
BEGIN
    SELECT o.id INTO v_id
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.name = 'Night Owl Arcade';

    PERFORM close_occupancy(v_id, '2000-01-01');
    RAISE NOTICE 'FAIL case 6: close date before open date was allowed';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE 'PASS case 6: close date before open date blocked';
END $$;

-- Case 7: closing a seed row adds exactly one audit row with both close dates.
-- Coastline Cuts has been open at 340 Driftwood Ln A since 2021-02-01.
DO $$
DECLARE
    v_id    INTEGER;
    v_count INTEGER;
    v_audit RECORD;
BEGIN
    SELECT o.id INTO v_id
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.name = 'Coastline Cuts';

    DELETE FROM occupancy_audit WHERE occupancy_id = v_id;
    PERFORM close_occupancy(v_id, '2024-03-31');

    SELECT COUNT(*) INTO v_count FROM occupancy_audit WHERE occupancy_id = v_id;
    SELECT action, old_row, new_row INTO v_audit
    FROM occupancy_audit WHERE occupancy_id = v_id;

    IF v_count = 1 AND v_audit.action = 'UPDATE'
       AND v_audit.old_row -> 'closed_on' = 'null'::jsonb
       AND v_audit.new_row ->> 'closed_on' = '2024-03-31' THEN
        RAISE NOTICE 'PASS case 7: one audit row with the old and new closed_on';
    ELSE
        RAISE NOTICE 'FAIL case 7: % audit rows, last one %', v_count, v_audit;
    END IF;
END $$;

-- Case 8: add_occupancy logs an INSERT with no old row.
DO $$
DECLARE
    v_id    INTEGER;
    v_audit RECORD;
BEGIN
    SELECT add_occupancy(a.id, 'Test Audit Cafe', 'Test Category', '2015-01-01', '2016-01-01')
    INTO v_id
    FROM addresses a WHERE a.street = '77 Harbor View Dr';

    SELECT action, old_row, new_row INTO v_audit
    FROM occupancy_audit WHERE occupancy_id = v_id;

    IF v_audit.action = 'INSERT' AND v_audit.old_row IS NULL
       AND v_audit.new_row ->> 'source' = 'manual' THEN
        RAISE NOTICE 'PASS case 8: insert logged';
    ELSE
        RAISE NOTICE 'FAIL case 8: audit row is %', v_audit;
    END IF;
END $$;

-- Case 9: deleting that row logs a DELETE that keeps the old row.
DO $$
DECLARE
    v_id    INTEGER;
    v_audit RECORD;
BEGIN
    SELECT o.id INTO v_id
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.name = 'Test Audit Cafe';

    DELETE FROM occupancies WHERE id = v_id;

    SELECT action, old_row, new_row INTO v_audit
    FROM occupancy_audit WHERE occupancy_id = v_id AND action = 'DELETE';

    IF v_audit.old_row ->> 'opened_on' = '2015-01-01' AND v_audit.new_row IS NULL THEN
        RAISE NOTICE 'PASS case 9: delete logged with the old row';
    ELSE
        RAISE NOTICE 'FAIL case 9: audit row is %', v_audit;
    END IF;
END $$;

-- Case 10: city rows are not logged.
DO $$
DECLARE
    v_id     INTEGER;
    v_before INTEGER;
    v_after  INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_before FROM occupancy_audit;

    INSERT INTO occupancies (address_id, business_id, opened_on, closed_on, source)
    SELECT a.id, b.id, '2001-01-01', '2002-01-01', 'city'
    FROM addresses a, businesses b
    WHERE a.street = '77 Harbor View Dr' AND b.name = 'Marina Dental'
    RETURNING id INTO v_id;

    UPDATE occupancies SET closed_on = '2002-06-01' WHERE id = v_id;
    DELETE FROM occupancies WHERE id = v_id;

    SELECT COUNT(*) INTO v_after FROM occupancy_audit;

    IF v_after = v_before THEN
        RAISE NOTICE 'PASS case 10: city rows not logged';
    ELSE
        RAISE NOTICE 'FAIL case 10: % audit rows added', v_after - v_before;
    END IF;
END $$;

ROLLBACK;
