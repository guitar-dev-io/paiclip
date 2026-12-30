"""SQLite + ที่เก็บไฟล์ + การตั้งค่า"""
import json, os, sqlite3, threading, time, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = Path(os.environ.get("DATA_DIR", ROOT / "data")).resolve()
MEDIA, CLIPS, WORK, CACHE, MUSIC = (DATA / n for n in ("media", "clips", "work", "cache", "music"))
for d in (DATA, MEDIA, CLIPS, WORK, CACHE, MUSIC):
    d.mkdir(parents=True, exist_ok=True)

_local = threading.local()

SCHEMA = """
CREATE TABLE IF NOT EXISTS docs(
  id TEXT PRIMARY KEY, kind TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, body TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS docs_kind ON docs(kind, created);
CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""


def conn():
    c = getattr(_local, "c", None)
    if c is None:
        c = sqlite3.connect(DATA / "paiclip.db", timeout=30, isolation_level=None)
        c.row_factory = sqlite3.Row
        c.execute("PRAGMA journal_mode=WAL")
        c.executescript(SCHEMA)
        _local.c = c
    return c


def _row(r):
    return {**json.loads(r["body"]), "id": r["id"], "created": r["created"], "updated": r["updated"]} if r else None


def add(kind, body, id=None):
    id = id or uuid.uuid4().hex[:16]
    now = time.time()
    conn().execute("INSERT INTO docs VALUES(?,?,?,?,?)", (id, kind, now, now, json.dumps(body, ensure_ascii=False)))
    return get(kind, id)


def get(kind, id):
    return _row(conn().execute("SELECT * FROM docs WHERE id=? AND kind=?", (id, kind)).fetchone())


def all(kind):
    return [_row(r) for r in conn().execute("SELECT * FROM docs WHERE kind=? ORDER BY created DESC", (kind,))]


def patch(kind, id, **changes):
    c = conn()
    c.execute("BEGIN IMMEDIATE")
    try:
        r = c.execute("SELECT body FROM docs WHERE id=? AND kind=?", (id, kind)).fetchone()
        if r:
            body = {**json.loads(r["body"]), **changes}
            c.execute("UPDATE docs SET body=?, updated=? WHERE id=?", (json.dumps(body, ensure_ascii=False), time.time(), id))
        c.execute("COMMIT")
    except BaseException:
        c.execute("ROLLBACK")
        raise
    return get(kind, id)


def delete(kind, id):
    conn().execute("DELETE FROM docs WHERE id=? AND kind=?", (id, kind))


# ---------- settings ----------
SECRET = ("gemini_key", "eleven_key", "shopee_secret")
DEFAULTS = {
    "gemini_key": "", "gemini_model": "gemini-3.8-flash", "gemini_tts_model": "gemini-3.8-flash-tts",
    "eleven_key": "", "eleven_model": "eleven_v3", "eleven_voice": "",
    "shopee_app_id": "", "shopee_secret": "", "extra_banned": "", "writer": "auto", "claude_model": "opus",
}
ENV = {k: k.upper() for k in DEFAULTS} | {"gemini_key": "GEMINI_API_KEY", "eleven_key": "ELEVENLABS_API_KEY"}


def raw(key, default=None):
    r = conn().execute("SELECT value FROM settings WHERE key=?", (key,)).fetchone()
    return r["value"] if r else default


def setting(key):
    return raw(key) or os.environ.get(ENV.get(key, ""), "") or DEFAULTS.get(key, "")


def save_setting(key, value):
    conn().execute("INSERT INTO settings VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", (key, value))


def public_settings():
    out = {}
    for k in DEFAULTS:
        v = setting(k)
        out[k] = ({"set": bool(v), "hint": "…" + v[-4:] if len(v) > 8 else ""}) if k in SECRET else v
    return out
