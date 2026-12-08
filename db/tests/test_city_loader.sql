-- test_city_loader.sql
-- Checks the rules in data/scripts/load_city_data.sql (issues #27, #28, #29)
-- on a handful of made-up rows. It runs the loader with \i, so psql needs
-- both files at the same relative paths. From the project root:
--   docker exec cursed_db mkdir -p /tmp/t/data/scripts /tmp/t/db/tests
--   docker cp data/scripts/load_city_data.sql cursed_db:/tmp/t/data/scripts/
--   docker cp db/tests/test_city_loader.sql cursed_db:/tmp/t/db/tests/
--   docker exec -w /tmp/t cursed_db psql -U cursed -d cursed_storefronts -f db/tests/test_city_loader.sql
-- (or, with psql installed locally:
--   psql -h localhost -U cursed -d cursed_storefronts -f db/tests/test_city_loader.sql)
-- Everything runs in one transaction that is rolled back, so a database that
-- already holds the real City data is left as it was.

\set ON_ERROR_STOP on
BEGIN;

TRUNCATE city_business_staging;
TRUNCATE load_rejects;

INSERT INTO city_business_staging (
    account_key, account_status, date_account_creation, date_business_start,
    date_cert_effective, date_cert_expiration, dba_name, naics_description,
    address_no, address_road, address_sfx, address_zip,
    address_pmb_box, address_po_box, clean_street, clean_unit
) VALUES
-- Case 1: same-day handover. HAND1 closes the day HAND2 opens.
('T-HAND1', 'Cancelled', '2000-01-01 12:00:00', '2000-01-01 12:00:00', '2004-07-01 12:00:00', '2005-06-30 12:00:00', 'Hand One', 'Test', '1', 'TEST', 'ST', '99999', '', '', '1 Test St', NULL),
('T-HAND2', 'Active',    '2005-06-30 12:00:00', '2005-06-30 12:00:00', '2026-07-01 12:00:00', '2027-06-30 12:00:00', 'Hand Two', 'Test', '1', 'TEST', 'ST', '99999', '', '', '1 Test St', NULL),
-- Case 2: a chain. A overlaps B, B overlaps C, A and C don't touch.
('T-CHAIN-A', 'Cancelled', '2000-01-01 12:00:00', '2000-01-01 12:00:00', '2009-01-01 12:00:00', '2010-01-01 12:00:00', 'Chain A', 'Test', '2', 'TEST', 'ST', '99999', '', '', '2 Test St', NULL),
('T-CHAIN-B', 'Cancelled', '2005-01-01 12:00:00', '2005-01-01 12:00:00', '2014-01-01 12:00:00', '2015-01-01 12:00:00', 'Chain B', 'Test', '2', 'TEST', 'ST', '99999', '', '', '2 Test St', NULL),
('T-CHAIN-C', 'Cancelled', '2012-01-01 12:00:00', '2012-01-01 12:00:00', '2019-01-01 12:00:00', '2020-01-01 12:00:00', 'Chain C', 'Test', '2', 'TEST', 'ST', '99999', '', '', '2 Test St', NULL),
-- Case 3: the same account_key twice at one address, overlapping.
('T-DUP', 'Cancelled', '2001-01-01 12:00:00', '2001-01-01 12:00:00', '2002-07-01 12:00:00', '2003-06-30 12:00:00', 'Dup', 'Test', '3', 'TEST', 'ST', '99999', '', '', '3 Test St', NULL),
('T-DUP', 'Cancelled', '2002-01-01 12:00:00', '2002-01-01 12:00:00', '2005-07-01 12:00:00', '2006-06-30 12:00:00', 'Dup', 'Test', '3', 'TEST', 'ST', '99999', '', '', '3 Test St', NULL),
-- Case 8: the same business at one address twice, years apart.
('T-BACK', 'Cancelled', '2001-01-01 12:00:00', '2001-01-01 12:00:00', '2002-07-01 12:00:00', '2003-06-30 12:00:00', 'Back', 'Test', '8', 'TEST', 'ST', '99999', '', '', '8 Test St', NULL),
('T-BACK', 'Cancelled', '2010-01-01 12:00:00', '2010-01-01 12:00:00', '2014-07-01 12:00:00', '2015-06-30 12:00:00', 'Back', 'Test', '8', 'TEST', 'ST', '99999', '', '', '8 Test St', NULL),
-- Case 4: private mailbox and PO box.
('T-PMB', 'Active', '2010-01-01 12:00:00', '2010-01-01 12:00:00', '2026-07-01 12:00:00', '2027-06-30 12:00:00', 'Pmb', 'Test', '4', 'TEST', 'ST', '99999', '123', '', '4 Test St', NULL),
('T-PO',  'Active', '2010-01-01 12:00:00', '2010-01-01 12:00:00', '2026-07-01 12:00:00', '2027-06-30 12:00:00', 'Po',  'Test', '',  '',     '',   '99999', '',    '77', NULL, NULL),
-- Case 5: impossible business start falls back to account creation.
('T-OLD', 'Cancelled', '1995-03-01 12:00:00', '0002-01-01 12:00:00', '1997-03-01 12:00:00', '1998-02-28 12:00:00', 'Old', 'Test', '5', 'TEST', 'ST', '99999', '', '', '5 Test St', NULL),
-- Case 6: cancelled certificate that expires in the future.
('T-FUTURE', 'Cancelled', '2020-01-01 12:00:00', '2020-01-01 12:00:00', '2098-01-01 12:00:00', '2099-01-01 12:00:00', 'Future', 'Test', '6', 'TEST', 'ST', '99999', '', '', '6 Test St', NULL),
-- Case 7: no street number.
('T-NOSTREET', 'Active', '2010-01-01 12:00:00', '2010-01-01 12:00:00', '2026-07-01 12:00:00', '2027-06-30 12:00:00', 'No Street', 'Test', '', 'TEST', 'ST', '99999', '', '', NULL, NULL);

\i data/scripts/load_city_data.sql

DO $$
DECLARE
    n INTEGER;
    d DATE;
BEGIN
    -- 1: both kept, earlier one closes the day before
    SELECT o.closed_on INTO d
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key = 'T-HAND1';
    IF d IS DISTINCT FROM DATE '2005-06-29' THEN
        RAISE EXCEPTION 'FAIL case 1: HAND1 closed_on is %, expected 2005-06-29', d;
    END IF;
    SELECT COUNT(*) INTO n
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key = 'T-HAND2';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 1: HAND2 not kept'; END IF;
    RAISE NOTICE 'PASS case 1: same-day handover trims the earlier tenant';

    -- 2: A and C kept, B rejected
    SELECT COUNT(*) INTO n
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key IN ('T-CHAIN-A', 'T-CHAIN-C');
    IF n <> 2 THEN RAISE EXCEPTION 'FAIL case 2: expected A and C kept, got %', n; END IF;
    SELECT COUNT(*) INTO n FROM load_rejects
    WHERE account_key = 'T-CHAIN-B' AND reason = 'overlapping occupancy';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 2: B not rejected as overlapping'; END IF;
    RAISE NOTICE 'PASS case 2: first opener wins, a chain keeps both ends';

    -- 3: the earlier row kept, the overlapping later row logged as a duplicate
    SELECT COUNT(*) INTO n
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key = 'T-DUP'
      AND o.opened_on = '2001-01-01' AND o.closed_on = '2003-06-30';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 3: earlier row not kept'; END IF;
    SELECT COUNT(*) INTO n FROM load_rejects
    WHERE account_key = 'T-DUP' AND reason = 'duplicate record';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 3: duplicate not logged'; END IF;
    RAISE NOTICE 'PASS case 3: duplicate account_key handled, no crash';

    -- 8: a business that left and came back keeps both stints
    SELECT COUNT(*) INTO n
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key = 'T-BACK';
    IF n <> 2 THEN RAISE EXCEPTION 'FAIL case 8: expected 2 stints, got %', n; END IF;
    RAISE NOTICE 'PASS case 8: business that came back keeps both stints';

    -- 4: mailbox rows rejected and no address made for them
    SELECT COUNT(*) INTO n FROM load_rejects
    WHERE account_key IN ('T-PMB', 'T-PO') AND reason = 'mailbox address';
    IF n <> 2 THEN RAISE EXCEPTION 'FAIL case 4: expected 2 mailbox rejects, got %', n; END IF;
    IF EXISTS (SELECT 1 FROM addresses WHERE street = '4 Test St') THEN
        RAISE EXCEPTION 'FAIL case 4: address created from a mailbox row';
    END IF;
    RAISE NOTICE 'PASS case 4: mailbox rows rejected, no address created';

    -- 5: falls back to account creation
    SELECT o.opened_on INTO d
    FROM occupancies o JOIN businesses b ON b.id = o.business_id
    WHERE b.account_key = 'T-OLD';
    IF d IS DISTINCT FROM DATE '1995-03-01' THEN
        RAISE EXCEPTION 'FAIL case 5: opened_on is %, expected 1995-03-01', d;
    END IF;
    RAISE NOTICE 'PASS case 5: impossible start date falls back to account creation';

    -- 6: future closing rejected
    SELECT COUNT(*) INTO n FROM load_rejects
    WHERE account_key = 'T-FUTURE' AND reason = 'date out of range';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 6: future closing not rejected'; END IF;
    RAISE NOTICE 'PASS case 6: cancelled certificate expiring in the future rejected';

    -- 7: missing street logged
    SELECT COUNT(*) INTO n FROM load_rejects
    WHERE account_key = 'T-NOSTREET' AND reason = 'missing street address';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL case 7: missing street not logged'; END IF;
    RAISE NOTICE 'PASS case 7: row with no street address logged';

    -- every staged row is accounted for
    SELECT (SELECT COUNT(*) FROM city_business_staging)
         - (SELECT COUNT(*) FROM occupancies WHERE source = 'city')
         - (SELECT COUNT(*) FROM load_rejects) INTO n;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: % staged rows unaccounted for', n; END IF;
    RAISE NOTICE 'PASS: every staged row is an occupancy or a reject';
END $$;

ROLLBACK;