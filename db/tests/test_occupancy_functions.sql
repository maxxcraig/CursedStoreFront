-- test_occupancy_functions.sql
-- Tests add_occupancy and close_occupancy from 009_occupancy_functions.sql.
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

ROLLBACK;
