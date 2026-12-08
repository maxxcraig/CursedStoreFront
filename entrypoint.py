import os
import subprocess
import sys

from dotenv import load_dotenv

load_dotenv()

subprocess.run([sys.executable, "-m", "db.migrate"], check=True)

from app.db import query
rows = query("SELECT 1 FROM addresses LIMIT 1")
if not rows:
    from pathlib import Path
    seed = Path("db/seed.sql").read_text()
    from app.db import get_connection
    with get_connection() as conn:
        conn.execute(seed)
    print("Seed data loaded.")

from app import create_app
app = create_app()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5001, debug=os.getenv("FLASK_DEBUG") == "1")
