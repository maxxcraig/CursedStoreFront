# SD Business Data

## Intro to what we have

We sourced the City of San Diego Open Data Portal's Business Tax Certificates dataset published by the City Treasurer. You can find the sourced information at this URL: https://data.sandiego.gov/datasets/business-tax-certificates/  

The Business Tax Certs dataset contains active and inactive business tax certificate records for the city of SD. Historical inactive periods are split into several CSV files by account creation period. 

The six files contain 633,317 total records. 

| File | Records | Status |
|---|---:|---|
| Active | 59,915 | 59,888 Active; 27 Pending |
| Inactive, 2015-current | 104,950 | Cancelled |
| Inactive, 2010-2014 | 78,250 | Cancelled |
| Inactive, 2000-2009 | 154,969 | Cancelled |
| Inactive, 1990-1999 | 125,415 | Cancelled |
| Inactive, pre-1990 | 109,818 | Cancelled |

Each file contains 27 columns. 

### Business information

- `account_key`
- `account_status`
- `business_owner_name`
- `ownership_type`
- `dba_name`
- `naics_sector`
- `naics_code`
- `naics_description`

### Dates

- `date_account_creation`
- `date_cert_expiration`
- `date_cert_effective`
- `date_business_start`

### Address and location

- `address_no`
- `address_pd`
- `address_road`
- `address_sfx`
- `address_no_fraction`
- `address_city`
- `address_state`
- `address_zip`
- `address_suite`
- `address_pmb_box`
- `address_po_box`
- `bid`
- `council_district`
- `lat`
- `lng`

The address fields and coordinates make it possible to associate
business records with locations.

## Historical Coverage

Account creation dates in the dowloaded data range from 1974 to 2026. The historical files are primarily divided by date_account_creation. 'date_business_start' predates account creation time to time, so the historical file in which a record appears shouldn't necessarily be treated as the period when the business began operating. 

## Do we have definitive business occupancy start and end dates?

Not definitively, but partially. As mentioned previously, the dataset contains 'date_business_start', providing a possible start date for the business. However, there is no explicit business closure date, move out date, or end of occupancy field. 'date_cert_expiration' records when the business tax certificate expired. Certificate expiration shouldn't automatically be treated as the date the business stopped operating or occupying an address. 

## Data Quality

Date quality problems were found during my first exploratory data analysis. 

Examples include:

- `date_business_start` values as early as year `0002` and `0021`
- `date_cert_effective` values such as year `0200` and dates as late as
  year `5201`
- `date_cert_expiration` values as early as year `0001` and as late as
  year `2201`
- some inactive records have certificate expiration dates extending
  into future years
- 11 `date_cert_effective` values in the pre-1990 file were missing or
  could not be parsed in the initial review

This should be validated and cleaned prior to usage in historical timelines. 

## Address Cleaning

The loader now standardizes address casing and common street suffixes before
records are inserted into `addresses`. Suite/unit values remain separate in
the `unit` field.

Using the same set of valid address records:

- Distinct raw addresses: **380,016**
- Distinct cleaned addresses: **380,015**

The cleaning rules therefore consolidated **1 duplicate address** in the
current City dataset.


## Loader results (issue #26)

Measured with all six City CSVs in `data/raw/` (633,317 records) by running
`python -m db.migrate` and then `python data/scripts/load_city_data.py`.

These are the counts before the Phase 2 fixes. The final counts, after
issues #27–#29 and #28, are in the "Overlaps (issue #28)" section below.

| Outcome | Rows | Share |
|---|---:|---:|
| Became a city occupancy | 513,651 | 81.1% |
| Rejected: overlapping occupancy | 102,709 | 16.2% |
| Rejected: missing street address | 13,573 | 2.1% |
| Rejected: invalid dates | 3,384 | 0.5% |
| **Staged** | **633,317** | 100% |

Of the 633,317 records, 513,651 (81.1%) became occupancies. The rest were
dropped for three reasons:

- **Overlapping occupancy (102,709).** Two records at the same address had
  overlapping dates, and the loader rejected both.
- **Missing street address (13,573).** These rows have no street number or
  street name, so they can't be placed at an address. They used to be
  dropped without a trace: the address insert skipped them and the later
  join quietly lost them. The loader now logs them in `load_rejects`, so
  every staged row is either an occupancy or a reject. 13,454 of them are
  PO box or private mailbox registrations (issue #27).
- **Invalid dates (3,384).** An opening date that couldn't be read, or a
  closing date before the opening date.

The loader now prints these counts by reason when it finishes.

### Addresses with the most overlap rejects

| Address | Overlap rejects | What it is |
|---|---:|---|
| 3500 Sports Arena Blvd | 3,819 | Swap meet: 3,648 are swap meet vendors|
| 2170 Coronado Ave | 1,180 | Swap meet: vendors and general merchandise |
| 639 13th St | 747 | Taxi lease office: drivers register their cab business here |
| 645 Ash St | 348 | Parking company offices (one record per lot) and personal care businesses |
| 753 15th St | 326 | Taxi lease office |
| 7825 Fay Ave, suite 200 | 288 | Shared office suite: software, legal, lending |
| 11995 El Camino Real | 257 | Real estate holding LLCs at one corporate address |
| 5510 Morehouse Dr, suite 200 | 249 | Professional services and real estate LLCs |
| 402 W Broadway, suite 400 | 240 | Shared office suite: legal and professional services |
| 1785 Hancock St, suite 100 | 225 | Professional services and property LLCs |

None of the top 10 is a mailbox store: only 7 of their rejects had a private
mailbox number. They are places where many businesses register at one
address without each holding the storefront: swap meets, taxi and parking
offices, and shared office suites. A missing suite number explains part of
it: 60,451 of the 102,709 overlap rejects (59%) had no unit.

## Mailbox addresses (issue #27)

A business registered to a PO box or a private mailbox (PMB) never occupied
the storefront at that address. Mailbox stores collect hundreds of these
"tenants", which created fake overlaps and fake cursed addresses.

The loader now rejects any row with something in `address_po_box` or
`address_pmb_box` as `mailbox address` before addresses are built, so these
registrations no longer create addresses or occupancies. Addresses left over
from earlier runs that existed only because of mailbox rows are deleted when
nothing else uses them.

| Outcome | Before | After |
|---|---:|---:|
| Became a city occupancy | 513,651 | 513,012 |
| Rejected: overlapping occupancy | 102,709 | 101,713 |
| Rejected: mailbox address | – | 15,094 |
| Rejected: missing street address | 13,573 | 119 |
| Rejected: invalid dates | 3,384 | 3,379 |
| **Staged** | **633,317** | **633,317** |

13,454 of the mailbox rows have no street address at all; the other 1,640
point to a street address, usually a mailbox store. Removing them also
removed 996 overlap rejects: those overlaps were mailbox registrations
colliding with each other or with real tenants. After the change, no address
in the database exists only because of mailbox rows.

## Dates (issue #29)

### Which column is the opening date

`date_cert_effective`, which the loader used as the opening date, is not when
a business opened. It is the start of the business's most recent certificate
period. The median gap between `date_business_start` and
`date_cert_effective` is 3,307 days (about 9 years) for active certificates
and 365 days for cancelled ones, so using it cut most histories down to their
final year.

A random sample of 20 businesses (drawn from a December 8 download of the
same files):

| Business | Status | Business start | Account created | Cert effective | Cert expires |
|---|---|---|---|---|---|
| Senior Helping Hands Home Care | Active | 2008-12-15 | 2009-01-05 | 2027-01-01 | 2027-12-31 |
| TK Urban Garden | Active | 2023-01-01 | 2024-09-11 | 2027-01-01 | 2027-12-31 |
| Franck Mabenga | Active | 2026-05-06 | 2026-05-06 | 2026-05-06 | 2027-05-31 |
| Korea House | Cancelled | 1985-05-01 | 1987-08-05 | 1991-06-01 | 1992-05-31 |
| Blue Water Value Passbook | Cancelled | 1989-03-29 | 1989-04-10 | 1989-03-29 | 1990-03-31 |
| Tron Man SD Co | Cancelled | 1990-05-31 | 1990-06-08 | 1990-05-31 | 1991-05-31 |
| Integrity Painting Company | Cancelled | 1992-06-29 | 1992-07-01 | 1994-07-01 | 1995-06-30 |
| Sam's Stump Removal | Cancelled | 1994-12-13 | 1994-12-14 | 2009-01-01 | 2009-12-31 |
| John Castle/Physician Assistant | Cancelled | 1995-01-01 | 1995-01-18 | 1998-01-01 | 1998-12-31 |
| Trolleycats | Cancelled | 1998-08-10 | 1998-08-12 | 2000-09-01 | 2001-08-31 |
| Chapman Consulting | Cancelled | 2000-04-03 | 2000-04-14 | 2001-05-01 | 2002-04-30 |
| Enewera Inc | Cancelled | 2000-07-31 | 2000-08-08 | 2001-08-01 | 2002-07-31 |
| San Diego Auto Connection | Cancelled | 2001-01-01 | 2000-12-22 | 2003-01-01 | 2003-12-31 |
| Winston Square LLC | Cancelled | 2004-07-01 | 2007-07-11 | 2018-07-01 | 2019-06-30 |
| Security F.S.E.-Twenty Eight | Cancelled | 2005-01-01 | 2008-04-25 | 2005-01-01 | 2005-01-01 |
| Capital Z LLC | Cancelled | 2011-07-01 | 2013-07-15 | 2011-07-01 | 2011-07-01 |
| Salon 101 | Cancelled | 2016-05-01 | 2016-06-20 | 2024-05-01 | 2025-04-30 |
| Cafe Maya | Cancelled | 2019-04-15 | 2019-04-15 | 2024-05-01 | 2025-04-30 |
| Original Concept Construction | Cancelled | 2020-12-31 | 2021-05-10 | 2025-01-01 | 2025-12-31 |
| Lit From Within | Cancelled | 2021-09-04 | 2021-09-17 | 2021-09-04 | 2021-09-04 |

In 14 of the 20, `date_cert_effective` is later than the business start,
often by years: Korea House ran 1985–1992 but would have been loaded as
1991–1992, and Salon 101 ran 2016–2025 but would have been 2024–2025. In the
other 6 the two dates are equal. `date_business_start` was never the worse
choice, and it is within two months of the account creation date in 14 of
the 20.

**Decision:** `opened_on` = `date_business_start`. When that is before 1970
or after today (years like 0002 or 5201; 210 rows), `date_account_creation`
is used instead, since every account creation date falls between 1974 and
today. A row with neither in range is rejected as `date out of range`.

One limit: the data holds only a business's latest address. A business that
moved within San Diego keeps its original start date, so its occupancy at
the new address may start too early.

### Closing dates

`closed_on` is `date_cert_expiration` for cancelled certificates and empty
(still open) for active and pending ones. A cancelled certificate that
expires after today was cancelled before it ran out, and the data doesn't
say when. Counting it as a closure in the future would inflate recent curse
scores. **Decision:** reject it as `date out of range`. A cancelled
certificate whose expiration date can't be read is rejected as
`invalid dates`, since it would otherwise look still open.

### Results

| Outcome | Before | After |
|---|---:|---:|
| Became a city occupancy | 513,012 | 416,558 |
| Rejected: overlapping occupancy | 101,713 | 194,386 |
| Rejected: mailbox address | 15,094 | 15,094 |
| Rejected: date out of range | – | 5,069 |
| Rejected: invalid dates | 3,379 | 2,091 |
| Rejected: missing street address | 119 | 119 |
| **Staged** | **633,317** | **633,317** |

City occupancies now open between 1970-01-01 and 2026-12-01, and the latest
close date is 2026-11-30.

Overlap rejects nearly double. With the real opening dates, each business's
time at an address is years longer than its last certificate period, so
twice as many records collide under the current rule of rejecting both sides
of an overlap. Those collisions were always in the data; the old dates hid
them. Issue #28 replaces that rule.

## Overlaps (issue #28)

The old loader rejected both sides of every overlap, which dropped businesses
that really were at an address. The new rule:

- A city row that overlaps a manual or seed occupancy is rejected; the loader
  never replaces those.
- When a tenant closes on the day the next one opens, its closing date moves
  back one day so both are kept.
- Each address's records are walked in order of opening date, and a record is
  kept only if it opens after the last kept tenant closed. The tenant that
  opened first stays and later overlapping ones are rejected. A tenant that is
  still open blocks every later record at that address.

Comparing each record with the last kept tenant, not with every other record,
matters for chains: if A overlaps B and B overlaps C but A and C don't touch,
rejecting B lets both A and C stay. The same `account_key` twice at one address
no longer breaks the final insert: an overlapping second row is logged as
`duplicate record` (none in the current files), and a business that left and
came back keeps both stays. `db/tests/test_city_loader.sql` checks each rule.

| Outcome | Before (after #29) | After |
|---|---:|---:|
| Became a city occupancy | 416,558 | 488,560 |
| Rejected: overlapping occupancy | 194,386 | 122,384 |
| Rejected: mailbox address | 15,094 | 15,094 |
| Rejected: date out of range | 5,069 | 5,069 |
| Rejected: invalid dates | 2,091 | 2,091 |
| Rejected: missing street address | 119 | 119 |
| **Staged** | **633,317** | **633,317** |

On the same input, the new rule rejects 37% fewer rows than the old one.
Overlap rejects are still above the 102,709 measured for issue #26. That is
because of issue #29: with the real opening dates, each business's time at an
address is years longer, so more records collide. Those collisions were always
in the data; the old dates hid them by cutting most histories to one year.