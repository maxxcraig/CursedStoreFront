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