import os

from flask import Flask
from .db import query


def create_app():
    """Build and configure the Flask app."""
    app = Flask(__name__)
    # Signs the session cookie that remembers an admin login (issue #36).
    # Without SECRET_KEY in .env, a random key is used and logins reset on restart.
    app.secret_key = os.getenv("SECRET_KEY") or os.urandom(32)

    @app.route("/health")
    def health():
        """Confirms the app is running and can reach the database."""
        try:
            query("SELECT 1")
            return {"status": "ok", "database": "connected"}
        except Exception as e:
            return {"status": "error", "database": str(e)}, 500
        
    from .routes import bp
    app.register_blueprint(bp)
    from .admin import admin
    app.register_blueprint(admin)

    return app
