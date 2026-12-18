"""Opaque browser session ID; actual DB token is stored only on the backend."""
import os
import sqlite3
import time
import secrets
from contextlib import closing
from pathlib import Path

class Store:
    def __init__(self, path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        with closing(self.connect()) as db, db:
            db.execute('CREATE TABLE IF NOT EXISTS sessions (sid TEXT PRIMARY KEY, account_id INTEGER NOT NULL, employee_id INTEGER NOT NULL, username TEXT NOT NULL, role TEXT NOT NULL, token TEXT NOT NULL, expires REAL NOT NULL)')
        try: os.chmod(self.path, 0o600)
        except OSError: pass
    def connect(self):
        db = sqlite3.connect(self.path, timeout=5)
        db.row_factory = sqlite3.Row
        return db
    def put(self, user, token):
        sid = secrets.token_urlsafe(32)
        with closing(self.connect()) as db, db:
            db.execute('DELETE FROM sessions WHERE expires <= ?', (time.time(),))
            db.execute('INSERT INTO sessions VALUES (?,?,?,?,?,?,?)', (sid, user['account_id'], user['employee_id'], user['username'], user['role_code'], token, time.time()+8*3600))
        return sid
    def get(self, sid):
        if not sid or not isinstance(sid, str): return None
        with closing(self.connect()) as db, db:
            row = db.execute('SELECT * FROM sessions WHERE sid=? AND expires>?', (sid,time.time())).fetchone()
            return dict(row) if row else None
    def delete(self, sid):
        if sid:
            with closing(self.connect()) as db, db:
                db.execute('DELETE FROM sessions WHERE sid=?',(sid,))
