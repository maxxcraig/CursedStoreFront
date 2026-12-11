from datetime import date

from flask import Blueprint, abort, render_template, request, session
from .db import query

bp = Blueprint("main", __name__)

# Curse score badges (issue #38). curse_score comes from curse_scores_mv
# (008_curse_materialized.sql), the same stored scores the leaderboard reads:
# closures in the last 10 years x 365 / average lifespan in days. One closure
# with a one-year average lifespan scores 1.0.
CURSED_AT = 3.0    # e.g. 3 closures averaging a year each, or 4 averaging 15 months
AT_RISK_AT = 1.0   # about one closure a year


@bp.app_context_processor
def curse_thresholds():
    """Make the thresholds available to every template, so the badges and the
    explanation on each page always agree."""
    return {"CURSED_AT": CURSED_AT, "AT_RISK_AT": AT_RISK_AT}


def curse_scores_for(address_ids):
    """Curse score for each of the given addresses, as {id: score}. Reads the
    same stored scores as the leaderboard, so every page agrees."""
    if not address_ids:
        return {}
    rows = query("SELECT id, curse_score FROM curse_scores_mv WHERE id = ANY(%s)",
                 (list(address_ids),))
    return {r["id"]: r["curse_score"] for r in rows}


PER_PAGE = 50


@bp.route("/")
def index():
    """Home page: addresses with their turnover count and current tenant,
    most turnover first, 50 per page (?page=N)."""
    total = query("SELECT COUNT(*) AS n FROM addresses")[0]["n"]
    last_page = max(1, -(-total // PER_PAGE))  # ceiling division

    # Bad or out-of-range ?page= values fall back to the nearest real page
    page = request.args.get("page", 1, type=int)
    page = min(max(page, 1), last_page)

    addresses = query("""
        SELECT a.id, a.street, a.unit, a.zip,
               COUNT(o.id) AS occupancy_count,
               MAX(b.name) FILTER (WHERE o.closed_on IS NULL) AS current_business
        FROM addresses a
        LEFT JOIN occupancies o ON o.address_id = a.id
        LEFT JOIN businesses  b ON b.id = o.business_id
        GROUP BY a.id
        ORDER BY occupancy_count DESC, a.street, a.id
        LIMIT %(limit)s OFFSET %(offset)s
    """, {"limit": PER_PAGE, "offset": (page - 1) * PER_PAGE})

    scores = curse_scores_for(a["id"] for a in addresses)
    for a in addresses:
        a["curse_score"] = scores.get(a["id"])

    return render_template("index.html", addresses=addresses, total=total,
                           page=page, last_page=last_page, per_page=PER_PAGE)


@bp.route("/search")
def search():
    """Search addresses by street or by any business that occupied them."""
    q = request.args.get("q", "").strip()
    results = []
    if q:
        # Two halves joined with UNION instead of one OR across the join,
        # so each half can use its trigram index (see docs/performance.md)
        results = query("""
            SELECT a.id, a.street, a.unit, a.zip
            FROM addresses a
            WHERE a.street ILIKE %(pattern)s
            UNION
            SELECT a.id, a.street, a.unit, a.zip
            FROM addresses a
            JOIN occupancies o ON o.address_id = a.id
            JOIN businesses  b ON b.id = o.business_id
            WHERE b.name ILIKE %(pattern)s
            ORDER BY street, unit
            LIMIT 50
        """, {"pattern": f"%{q.replace('%', r'\%').replace('_', r'\_')}%"})
    scores = curse_scores_for(r["id"] for r in results)
    for r in results:
        r["curse_score"] = scores.get(r["id"])
    return render_template("search.html", q=q, results=results)


@bp.route("/leaderboard")
def leaderboard():
    """Most cursed storefronts: highest curse score first.

    Reads the stored scores in curse_scores_mv (008_curse_materialized.sql),
    which are refreshed after each data load.
    """
    rows = query("""
        SELECT id, street, unit, zip, occupancy_count, curse_score,
               closures_last_10y AS recent_closures,
               ROUND(avg_lifespan_days / 30.0, 1) AS avg_lifespan_months
        FROM curse_scores_mv
        WHERE occupancy_count >= 2
        ORDER BY curse_score DESC, occupancy_count DESC, avg_lifespan_months ASC NULLS LAST
        LIMIT 25
    """)
    return render_template("leaderboard.html", rows=rows)

@bp.route("/address/<int:address_id>")
def address_detail(address_id):
    """Address page: one storefront and every business that has occupied it."""
    rows = query("SELECT id, street, unit, city, zip FROM addresses WHERE id = %s",
                 (address_id,))
    if not rows:
        abort(404)
    address = rows[0]
    address["curse_score"] = curse_scores_for([address_id]).get(address_id)

    # Oldest first, so the page reads like a timeline
    occupancies = query("""
        SELECT o.id, o.source, b.name, c.name AS category, o.opened_on, o.closed_on
        FROM occupancies o
        JOIN businesses b ON b.id = o.business_id
        LEFT JOIN categories c ON c.id = b.category_id
        WHERE o.address_id = %s
        ORDER BY o.opened_on
    """, (address_id,))

    # Chart data for the timeline (issue #7). Dates become ISO strings so
    # Jinja's tojson filter can pass them to JavaScript. Businesses that are
    # still open get today's date as their end, so their bar runs to today.
    today = date.today()
    timeline = [
        {
            "name": o["name"],
            "start": o["opened_on"].isoformat(),
            "end": (o["closed_on"] or today).isoformat(),
            "open": o["closed_on"] is None,
        }
        for o in occupancies
    ]

    return render_template("address.html", address=address,
                           occupancies=occupancies, timeline=timeline,
                           is_admin=session.get("is_admin", False),
                           today=today.isoformat())
