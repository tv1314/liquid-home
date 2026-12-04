"""SQLite 存储：建表、连接管理。

设计要点（对应 docs/后端接口文档.md）：
- 每个作用域（公共桌面 / 每个用户的桌面）是一份独立的 dataset，用 `scope_key`
  （`public` 或 `user:<id>`）在每张表里分区，互不影响；
- 位置是真实数据（自由坐标），`blocks.x/y/w/h` 存当前断点，`layouts` 存各断点快照；
- 图标/文件夹整体以 JSON 存在 `blocks.item`（前端模型就是一棵树），其余字段
  仍然落列，方便查询与约束；
- 便签坐标 0–1 归一化，与网格无关。
"""

from __future__ import annotations

import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

SCHEMA = """
PRAGMA journal_mode = WAL;

CREATE TABLE IF NOT EXISTS meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  username      TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  nickname      TEXT NOT NULL DEFAULT '',
  avatar_url    TEXT,
  role          TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('admin', 'user')),
  created_at    TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  jti        TEXT PRIMARY KEY,
  user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  revoked    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS settings (
  scope_key  TEXT PRIMARY KEY,
  data       TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS desktops (
  scope_key  TEXT PRIMARY KEY,
  columns    INTEGER NOT NULL DEFAULT 12,
  revision   INTEGER NOT NULL DEFAULT 1,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pages (
  scope_key  TEXT NOT NULL REFERENCES desktops(scope_key) ON DELETE CASCADE,
  page_index INTEGER NOT NULL,
  PRIMARY KEY (scope_key, page_index)
);

CREATE TABLE IF NOT EXISTS blocks (
  scope_key   TEXT NOT NULL REFERENCES desktops(scope_key) ON DELETE CASCADE,
  id          TEXT NOT NULL,
  page        INTEGER NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('icon', 'widget')),
  x           INTEGER NOT NULL,
  y           INTEGER NOT NULL,
  w           INTEGER NOT NULL,
  h           INTEGER NOT NULL,
  layouts     TEXT NOT NULL DEFAULT '{}',
  item        TEXT,
  widget_type TEXT,
  config      TEXT NOT NULL DEFAULT '{}',
  ord         INTEGER NOT NULL,
  PRIMARY KEY (scope_key, id)
);

CREATE INDEX IF NOT EXISTS blocks_by_page ON blocks(scope_key, page, ord);

CREATE TABLE IF NOT EXISTS notes (
  scope_key   TEXT NOT NULL REFERENCES desktops(scope_key) ON DELETE CASCADE,
  id          TEXT NOT NULL,
  page        INTEGER NOT NULL,
  x           REAL NOT NULL,
  y           REAL NOT NULL,
  w           REAL NOT NULL,
  h           REAL NOT NULL,
  title       TEXT NOT NULL DEFAULT '',
  text        TEXT NOT NULL DEFAULT '',
  color_index INTEGER NOT NULL DEFAULT 0,
  font_size   REAL NOT NULL DEFAULT 15,
  locked      INTEGER NOT NULL DEFAULT 0,
  z           INTEGER NOT NULL DEFAULT 1,
  layouts     TEXT NOT NULL DEFAULT '{}',
  ord         INTEGER NOT NULL,
  PRIMARY KEY (scope_key, id)
);

CREATE INDEX IF NOT EXISTS notes_by_page ON notes(scope_key, page, z);

CREATE TABLE IF NOT EXISTS search_history (
  user_id      INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  query        TEXT NOT NULL,
  hits         INTEGER NOT NULL DEFAULT 1,
  last_used_at TEXT NOT NULL,
  PRIMARY KEY (user_id, query)
);

CREATE INDEX IF NOT EXISTS search_history_recent
  ON search_history(user_id, last_used_at DESC);

CREATE TABLE IF NOT EXISTS counters (
  scope_key TEXT NOT NULL,
  prefix    TEXT NOT NULL,
  value     INTEGER NOT NULL,
  PRIMARY KEY (scope_key, prefix)
);

CREATE TABLE IF NOT EXISTS uploads (
  id         TEXT PRIMARY KEY,
  user_id    INTEGER REFERENCES users(id) ON DELETE SET NULL,
  scope      TEXT NOT NULL DEFAULT 'user',
  purpose    TEXT NOT NULL,
  rel_path   TEXT NOT NULL,
  mime       TEXT NOT NULL,
  bytes      INTEGER NOT NULL,
  width      INTEGER,
  height     INTEGER,
  created_at TEXT NOT NULL
);
"""


class Database:
    def __init__(self, path: Path | str) -> None:
        self.path = Path(path)

    def init(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.open() as conn:
            conn.executescript(SCHEMA)

    @contextmanager
    def open(self) -> Iterator[sqlite3.Connection]:
        """一次请求一条连接；SQLite 打开很快，避免跨线程共享。"""
        conn = sqlite3.connect(self.path, timeout=15)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        conn.execute("PRAGMA busy_timeout = 15000")
        try:
            yield conn
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()
