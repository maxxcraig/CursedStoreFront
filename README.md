# Cursed Storefronts

CS 514 final project: tracking the business history of San Diego commercial
addresses to find the storefronts where businesses keep failing.

**Stack:** PostgreSQL 16 (Docker) · Python / Flask · Bootstrap · Chart.js

## Setup

### 1. Install prerequisites
- [Docker Desktop](https://www.docker.com/products/docker-desktop/), which must be open whenever you work on the project

### 2. Clone and configure
```
git clone <repo-url>
cd CursedStoreFront
cp .env.example .env
```
Open `.env` and set your own `DB_PASSWORD` before the next step.

### 3. Run with Docker
```
docker compose up
```
App will be at http://localhost:5001. Seed data loads automatically on first run.

Steps 4–8 below are only needed for local development without Docker.

### 4. Create a virtual environment and install packages
```
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```
Run `source .venv/bin/activate` every time you open a new terminal.

### 5. Start the database
```
docker compose up -d
```

### 6. Create tables and load sample data
Wait a few seconds after step 5, then:
```
python -m db.migrate --seed
```
This applies every migration in `db/migrations/` in order, then loads the
sample data. When teammates add new migrations, just run
`python -m db.migrate` again. It only applies the new ones.
Only use `--seed` on a fresh database, or the sample data will be duplicated.

### 7. Load City business data

Download the City of San Diego Business Tax Certificate CSV files into:

```text
data/raw/
```

Then run:

```
python -m db.migrate
python data/scripts/load_city_data.py
```

The loader stages the raw CSVs, inserts City addresses, businesses, categories, and occupancies, and records rows that cannot be loaded in load_rejects.

For occupancies, the loader uses the certificate effective date as opened_on. Cancelled certificates use the certificate expiration date as closed_on, while active and pending certificates remain open ended.

Files in data/raw/ are ignored by Git and should not be committed.

### 8. Run the app
```
python run.py
```
- App: http://localhost:5001
- Health check: http://localhost:5001/health (should say `"database": "connected"`)

## Project structure
```
app/            Flask app: routes, database helper, templates, static files
db/migrations/  SQL files that build the schema, run in number order
db/seed.sql     Fake starter data
data/scripts/   Scripts that load and process real city data
data/raw/       Downloaded datasets (not committed)
docs/           ER diagram, screenshots, project documents
```
## Team workflow
1. Pick up an issue assigned to you on GitHub.
2. Create a branch for it: `git checkout -b issue-12-short-name`
3. Commit as you go, with clear messages.
4. Push and open a pull request that says `Closes #12`.
5. Max reviews and merges into `main`.

Never push directly to `main`. Log any AI help in `AI_USAGE.md`.

## Rules for database code
- Always pass user input as parameters: `query("... WHERE street = %s", (value,))`.
  Never build SQL with f-strings, because that allows SQL injection.
- Schema changes go in a **new** numbered migration file. Don't edit old ones
  after they've been merged.

## Troubleshooting
| Problem | Fix |
|---|---|
| `password authentication failed` | Reset the database: `docker compose down -v`, `docker compose up -d`, then rerun step 6 |
| `connection refused` | Docker Desktop isn't open, or run `docker compose up -d` |
| `No module named 'flask'` | Activate the venv: `source .venv/bin/activate` |
| Port 5432 already in use | You have Postgres installed locally. Change the port to `"5433:5432"` in `docker-compose.yml` and `DB_PORT=5433` in `.env` |
| Empty table on home page | Run `seed.sql` (step 6) |

`docker compose down -v` deletes all database data. That's fine for seed data,
but rerun any data-loading scripts afterward.
