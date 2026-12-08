DELETE FROM occupancies
WHERE source = 'city';

INSERT INTO categories (name)
SELECT DISTINCT COALESCE(
    NULLIF(BTRIM(naics_description), ''),
    NULLIF(BTRIM(naics_sector), ''),
    'Unknown'
)
FROM city_business_staging
ON CONFLICT DO NOTHING;

-- Issue #27: a business registered to a PO box or a private mailbox (PMB)
-- never occupied the storefront. Mailbox stores collect hundreds of these
-- "tenants", which made fake overlaps and fake cursed addresses. Reject them
-- before any address is created from them.
INSERT INTO load_rejects (account_key, reason, raw_row)
SELECT account_key, 'mailbox address', to_jsonb(s)
FROM city_business_staging s
WHERE NULLIF(BTRIM(address_pmb_box), '') IS NOT NULL
   OR NULLIF(BTRIM(address_po_box), '') IS NOT NULL;

-- Issue #26: rows with no street number or street name can't be placed at an
-- address. They used to be dropped without a trace; log them so every staged
-- row ends up either as an occupancy or in load_rejects.
INSERT INTO load_rejects (account_key, reason, raw_row)
SELECT account_key, 'missing street address', to_jsonb(s)
FROM city_business_staging s
WHERE (NULLIF(BTRIM(address_no), '') IS NULL
       OR NULLIF(BTRIM(address_road), '') IS NULL)
  AND NULLIF(BTRIM(address_pmb_box), '') IS NULL
  AND NULLIF(BTRIM(address_po_box), '') IS NULL;
  
INSERT INTO addresses (street, unit, city, zip, lat, lng)
SELECT DISTINCT
    clean_street,
    clean_unit,
    COALESCE(NULLIF(BTRIM(address_city), ''), 'San Diego'),
    NULLIF(BTRIM(address_zip), ''),
    CASE WHEN pg_input_is_valid(lat, 'numeric') THEN lat::numeric END,
    CASE WHEN pg_input_is_valid(lng, 'numeric') THEN lng::numeric END
FROM city_business_staging
WHERE NULLIF(BTRIM(address_no), '') IS NOT NULL
  AND NULLIF(BTRIM(address_road), '') IS NOT NULL
  AND NULLIF(BTRIM(address_pmb_box), '') IS NULL
  AND NULLIF(BTRIM(address_po_box), '') IS NULL
ON CONFLICT DO NOTHING;

-- Issue #27: earlier runs made addresses from mailbox rows. Delete any that
-- no other row uses and that have no occupancies.
DELETE FROM addresses a
WHERE EXISTS (
        SELECT 1
        FROM city_business_staging s
        WHERE (NULLIF(BTRIM(s.address_pmb_box), '') IS NOT NULL
               OR NULLIF(BTRIM(s.address_po_box), '') IS NOT NULL)
          AND s.clean_street = a.street
          AND s.clean_unit IS NOT DISTINCT FROM a.unit
          AND NULLIF(BTRIM(s.address_zip), '') IS NOT DISTINCT FROM a.zip
      )
  AND NOT EXISTS (
        SELECT 1
        FROM city_business_staging s
        WHERE NULLIF(BTRIM(s.address_pmb_box), '') IS NULL
          AND NULLIF(BTRIM(s.address_po_box), '') IS NULL
          AND s.clean_street = a.street
          AND s.clean_unit IS NOT DISTINCT FROM a.unit
          AND NULLIF(BTRIM(s.address_zip), '') IS NOT DISTINCT FROM a.zip
      )
  AND NOT EXISTS (SELECT 1 FROM occupancies o WHERE o.address_id = a.id);

INSERT INTO businesses (
    name,
    category_id,
    account_key,
    owner_name,
    ownership_type,
    naics_code
)
SELECT DISTINCT ON (s.account_key)
    COALESCE(NULLIF(BTRIM(s.dba_name), ''), NULLIF(BTRIM(s.business_owner_name), '')),
    c.id,
    BTRIM(s.account_key),
    NULLIF(BTRIM(s.business_owner_name), ''),
    NULLIF(BTRIM(s.ownership_type), ''),
    NULLIF(BTRIM(s.naics_code), '')
FROM city_business_staging s
JOIN categories c
  ON c.name = COALESCE(
        NULLIF(BTRIM(s.naics_description), ''),
        NULLIF(BTRIM(s.naics_sector), ''),
        'Unknown'
     )
WHERE NULLIF(BTRIM(s.account_key), '') IS NOT NULL
ORDER BY s.account_key
ON CONFLICT (account_key) DO NOTHING;

-- Issue #29: opened_on is date_business_start. date_cert_effective, used
-- before, is the start of the business's LAST certificate period, so it cut
-- most histories down to their final year (see docs/data.md). When the
-- business start is outside 1970..today (years like 0002 or 5201), the
-- account creation date is used instead.
CREATE TEMP TABLE city_candidates AS
SELECT
    s.account_key,
    a.id AS address_id,
    b.id AS business_id,
    CASE
        WHEN (CASE WHEN pg_input_is_valid(s.date_business_start, 'timestamp')
                   THEN s.date_business_start::timestamp::date END)
             BETWEEN DATE '1970-01-01' AND CURRENT_DATE
        THEN s.date_business_start::timestamp::date
        WHEN (CASE WHEN pg_input_is_valid(s.date_account_creation, 'timestamp')
                   THEN s.date_account_creation::timestamp::date END)
             BETWEEN DATE '1970-01-01' AND CURRENT_DATE
        THEN s.date_account_creation::timestamp::date
    END AS opened_on,
    CASE
        WHEN s.account_status = 'Cancelled'
         AND pg_input_is_valid(s.date_cert_expiration, 'timestamp')
        THEN s.date_cert_expiration::timestamp::date
    END AS closed_on,
    to_jsonb(s) AS raw_row
FROM city_business_staging s
JOIN businesses b
  ON b.account_key = BTRIM(s.account_key)
JOIN addresses a
  ON a.street = s.clean_street
 AND a.unit IS NOT DISTINCT FROM s.clean_unit
 AND a.zip IS NOT DISTINCT FROM NULLIF(BTRIM(s.address_zip), '')
WHERE NULLIF(BTRIM(s.address_pmb_box), '') IS NULL
  AND NULLIF(BTRIM(s.address_po_box), '') IS NULL;
 
-- Issue #29: no usable opening date between 1970 and today, or a Cancelled
-- certificate that expires after today. That certificate was cancelled
-- early and the real closing date is unknown, so it is rejected rather than
-- counted as a closure in the future.
INSERT INTO load_rejects (account_key, reason, raw_row)
SELECT account_key, 'date out of range', raw_row
FROM city_candidates
WHERE opened_on IS NULL
   OR closed_on > CURRENT_DATE;

DELETE FROM city_candidates
WHERE opened_on IS NULL
   OR closed_on > CURRENT_DATE;

-- A closing date before the opening date, or a Cancelled certificate whose
-- expiration date can't be read (it would otherwise look still open).
INSERT INTO load_rejects (account_key, reason, raw_row)
SELECT account_key, 'invalid dates', raw_row
FROM city_candidates
WHERE closed_on < opened_on
   OR (raw_row->>'account_status' = 'Cancelled' AND closed_on IS NULL);

DELETE FROM city_candidates
WHERE closed_on < opened_on
   OR (raw_row->>'account_status' = 'Cancelled' AND closed_on IS NULL);
INSERT INTO load_rejects (account_key, reason, raw_row)
SELECT DISTINCT c1.account_key, 'overlapping occupancy', c1.raw_row
FROM city_candidates c1
JOIN city_candidates c2
  ON c1.address_id = c2.address_id
 AND c1.account_key <> c2.account_key
 AND daterange(c1.opened_on, c1.closed_on, '[]')
     &&
     daterange(c2.opened_on, c2.closed_on, '[]');

DELETE FROM city_candidates c
WHERE EXISTS (
    SELECT 1
    FROM city_candidates other
    WHERE other.address_id = c.address_id
      AND other.account_key <> c.account_key
      AND daterange(c.opened_on, c.closed_on, '[]')
          &&
          daterange(other.opened_on, other.closed_on, '[]')
);

INSERT INTO occupancies (
    address_id,
    business_id,
    opened_on,
    closed_on,
    source
)
SELECT address_id, business_id, opened_on, closed_on, 'city'
FROM city_candidates;