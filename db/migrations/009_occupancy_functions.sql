-- 009_occupancy_functions.sql
-- Issue #32: one function for each change the admin page can make.
--
--   add_occupancy    puts a business at an address and returns the new id
--   close_occupancy  sets the close date on an open occupancy
--
-- Rows written here get source 'manual'. Neither function catches errors, so
-- the no-overlap and date checks reach the caller as they are.

ALTER TABLE occupancies DROP CONSTRAINT occupancies_source_check;
ALTER TABLE occupancies
    ADD CONSTRAINT occupancies_source_check
    CHECK (source IN ('seed', 'city', 'fake', 'manual'));

CREATE FUNCTION add_occupancy(
    p_address_id    INTEGER,
    p_business_name TEXT,
    p_category_name TEXT,
    p_opened_on     DATE,
    p_closed_on     DATE DEFAULT NULL
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_category_id  INTEGER;
    v_business_id  INTEGER;
    v_occupancy_id INTEGER;
BEGIN
    INSERT INTO categories (name) VALUES (p_category_name)
    ON CONFLICT (name) DO NOTHING;
    SELECT id INTO v_category_id FROM categories WHERE name = p_category_name;

    -- Business names aren't unique, so reuse the oldest one with this name.
    SELECT id INTO v_business_id
    FROM businesses
    WHERE name = p_business_name
    ORDER BY id
    LIMIT 1;

    IF v_business_id IS NULL THEN
        INSERT INTO businesses (name, category_id)
        VALUES (p_business_name, v_category_id)
        RETURNING id INTO v_business_id;
    END IF;

    INSERT INTO occupancies (address_id, business_id, opened_on, closed_on, source)
    VALUES (p_address_id, v_business_id, p_opened_on, p_closed_on, 'manual')
    RETURNING id INTO v_occupancy_id;

    RETURN v_occupancy_id;
END $$;

CREATE FUNCTION close_occupancy(
    p_occupancy_id INTEGER,
    p_closed_on    DATE
) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE
    v_closed_on DATE;
BEGIN
    SELECT closed_on INTO v_closed_on
    FROM occupancies
    WHERE id = p_occupancy_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'occupancy % does not exist', p_occupancy_id;
    END IF;
    IF v_closed_on IS NOT NULL THEN
        RAISE EXCEPTION 'occupancy % is already closed', p_occupancy_id;
    END IF;

    UPDATE occupancies SET closed_on = p_closed_on WHERE id = p_occupancy_id;
END $$;
