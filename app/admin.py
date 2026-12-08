"""Admin pages (issue #36): add, close and delete occupancies by hand.

Only someone who has entered ADMIN_PASSWORD (from .env) can use these routes.
All changes go through the database functions from 009_occupancy_functions.sql,
so the no-overlap and date rules are enforced by Postgres, not by this file.
"""
import hmac
import os
from datetime import date
from functools import wraps

import psycopg
from flask import (Blueprint, abort, flash, redirect, render_template, request,
                   session, url_for)

from .db import get_connection, query

admin = Blueprint("admin", __name__)


def is_admin():
    return session.get("is_admin", False)


def admin_required(view):
    @wraps(view)
    def wrapper(*args, **kwargs):
        if not is_admin():
            abort(403)
        return view(*args, **kwargs)
    return wrapper


def refresh_curse_scores():
    """Recompute the stored curse scores so the leaderboard and badges show
    the change right away. CONCURRENTLY keeps the leaderboard readable while
    it runs; it needs its own connection outside a transaction."""
    with get_connection() as conn:
        conn.autocommit = True
        conn.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY curse_scores_mv")


def parse_date(value, field, required=True):
    """Turn a form's YYYY-MM-DD into a date, or flash an error and return None."""
    value = (value or "").strip()
    if not value:
        if required:
            flash(f"{field} is required.", "danger")
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        flash(f"{field} must be a valid date.", "danger")
        return None


@admin.route("/admin/login", methods=["GET", "POST"])
def login():
    next_url = request.values.get("next") or url_for("main.index")
    if not next_url.startswith("/"):  # only send people back to our own pages
        next_url = url_for("main.index")
    if request.method == "POST":
        expected = os.getenv("ADMIN_PASSWORD", "")
        given = request.form.get("password", "")
        if expected and hmac.compare_digest(given.encode(), expected.encode()):
            session["is_admin"] = True
            flash("Logged in as admin.", "success")
            return redirect(next_url)
        flash("Wrong password." if expected else "ADMIN_PASSWORD is not set in .env.", "danger")
    return render_template("admin_login.html", next_url=next_url)


@admin.route("/admin/logout", methods=["POST"])
def logout():
    session.pop("is_admin", None)
    flash("Logged out.", "success")
    return redirect(request.form.get("next") or url_for("main.index"))


@admin.route("/address/<int:address_id>/occupancies", methods=["POST"])
@admin_required
def add(address_id):
    back = redirect(url_for("main.address_detail", address_id=address_id))
    name = request.form.get("name", "").strip()
    category = request.form.get("category", "").strip() or "Other"
    opened_on = parse_date(request.form.get("opened_on"), "Opened date")
    closed_on = parse_date(request.form.get("closed_on"), "Closed date", required=False)
    if not name:
        flash("Business name is required.", "danger")
    if not name or opened_on is None or (request.form.get("closed_on") and closed_on is None):
        return back

    try:
        query("SELECT add_occupancy(%s, %s, %s, %s, %s) AS id",
              (address_id, name, category, opened_on, closed_on))
    except psycopg.errors.ExclusionViolation:
        flash("That overlaps another business at this address.", "danger")
        return back
    except psycopg.errors.CheckViolation:
        flash("The closed date can't be before the opened date.", "danger")
        return back
    except psycopg.errors.ForeignKeyViolation:
        abort(404)

    refresh_curse_scores()
    flash(f"Added {name}.", "success")
    return back


@admin.route("/occupancies/<int:occupancy_id>/close", methods=["POST"])
@admin_required
def close(occupancy_id):
    rows = query("SELECT address_id FROM occupancies WHERE id = %s", (occupancy_id,))
    if not rows:
        abort(404)
    back = redirect(url_for("main.address_detail", address_id=rows[0]["address_id"]))
    closed_on = parse_date(request.form.get("closed_on") or date.today().isoformat(),
                           "Closed date")
    if closed_on is None:
        return back

    try:
        query("SELECT close_occupancy(%s, %s)", (occupancy_id, closed_on))
    except psycopg.errors.CheckViolation:
        flash("The closed date can't be before the opened date.", "danger")
        return back
    except psycopg.errors.RaiseException as e:  # e.g. "already closed"
        flash(str(e.diag.message_primary).capitalize() + ".", "danger")
        return back

    refresh_curse_scores()
    flash("Marked closed.", "success")
    return back


@admin.route("/occupancies/<int:occupancy_id>/delete", methods=["POST"])
@admin_required
def delete(occupancy_id):
    # Only rows added by hand can be deleted; city and seed data are left alone.
    rows = query("""
        DELETE FROM occupancies
        WHERE id = %s AND source = 'manual'
        RETURNING address_id
    """, (occupancy_id,))
    if not rows:
        abort(404)
    refresh_curse_scores()
    flash("Deleted.", "success")
    return redirect(url_for("main.address_detail", address_id=rows[0]["address_id"]))
