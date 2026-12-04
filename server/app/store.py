"""持久化层：账号、设置、桌面（块/页/便签）、上传记录。"""

from __future__ import annotations

import json
import re
import secrets
import sqlite3
from datetime import datetime, timezone
from typing import Any, Iterable
from urllib.parse import urlsplit

from . import seed
from .config import Config
from .db import Database
from .errors import ApiError
from .schemas import (
    AccountUpdateIn,
    BlockIn,
    BlockPatch,
    DesktopSaveIn,
    LayoutSaveIn,
    NoteIn,
    NotePatch,
    SettingsIn,
    normalize_layouts,
)
from .security import (
    TokenError,
    decode_token,
    encode_token,
    hash_password,
    new_jti,
    verify_password,
)
from .util import dump_json, iso, load_json, parse_iso, utc_now, utc_now_iso

SCOPE_PUBLIC = "public"

USERNAME_RE = re.compile(r"^[A-Za-z0-9_.\-]{3,32}$")


def user_scope(user_id: int) -> str:
    return f"user:{user_id}"


def scope_name(scope_key: str) -> str:
    return "public" if scope_key == SCOPE_PUBLIC else "user"


class Store:
    def __init__(self, db: Database, config: Config) -> None:
        self.db = db
        self.config = config
        self.secret = config.secret or ""

    # ------------------------------------------------------------------
    # 初始化
    # ------------------------------------------------------------------

    def init(self) -> None:
        self.db.init()
        with self.db.open() as conn:
            # 老库补 revision 列（用于避免多窗口互相覆盖）。
            columns = {
                row["name"] for row in conn.execute("PRAGMA table_info(desktops)")
            }
            if "revision" not in columns:
                conn.execute(
                    "ALTER TABLE desktops ADD COLUMN revision INTEGER NOT NULL DEFAULT 1"
                )
            note_columns = {
                row["name"] for row in conn.execute("PRAGMA table_info(notes)")
            }
            if "layouts" not in note_columns:
                conn.execute(
                    "ALTER TABLE notes ADD COLUMN layouts TEXT NOT NULL DEFAULT '{}'"
                )

            row = conn.execute("SELECT value FROM meta WHERE key = 'secret'").fetchone()
            if self.config.secret:
                secret = self.config.secret
                conn.execute(
                    "INSERT INTO meta(key, value) VALUES('secret', ?) "
                    "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    (secret,),
                )
            elif row is None:
                secret = secrets.token_hex(32)
                conn.execute("INSERT INTO meta(key, value) VALUES('secret', ?)", (secret,))
            else:
                secret = row["value"]
            self.secret = secret

            self._ensure_admin(conn)
            self._migrate_legacy_admin(conn)
            self._ensure_scope(conn, SCOPE_PUBLIC, with_demo=True)
            self._migrate_media_urls(conn)

    @staticmethod
    def _relative_media(value: Any) -> Any:
        """把 http(s) 域名的 /media/... 地址压成相对路径。"""
        if isinstance(value, str):
            parsed = urlsplit(value)
            if parsed.scheme in ("http", "https") and parsed.path.startswith("/media/"):
                return parsed.path + (f"?{parsed.query}" if parsed.query else "")
            return value
        if isinstance(value, list):
            return [Store._relative_media(item) for item in value]
        if isinstance(value, dict):
            return {key: Store._relative_media(item) for key, item in value.items()}
        return value

    def _migrate_media_urls(self, conn: sqlite3.Connection) -> None:
        now = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
        changed_scopes: set[str] = set()
        for row in conn.execute("SELECT scope_key, data FROM settings").fetchall():
            try:
                data = json.loads(row["data"])
            except (TypeError, ValueError):
                continue
            migrated = self._relative_media(data)
            if migrated != data:
                conn.execute(
                    "UPDATE settings SET data = ?, updated_at = ? WHERE scope_key = ?",
                    (json.dumps(migrated, ensure_ascii=False), now, row["scope_key"]),
                )
        for row in conn.execute(
            "SELECT scope_key, id, item FROM blocks WHERE item IS NOT NULL"
        ).fetchall():
            try:
                item = json.loads(row["item"])
            except (TypeError, ValueError):
                continue
            migrated = self._relative_media(item)
            if migrated != item:
                conn.execute(
                    "UPDATE blocks SET item = ? WHERE scope_key = ? AND id = ?",
                    (json.dumps(migrated, ensure_ascii=False), row["scope_key"], row["id"]),
                )
                changed_scopes.add(row["scope_key"])
        for scope_key in changed_scopes:
            conn.execute(
                "UPDATE desktops SET revision = revision + 1, updated_at = ? "
                "WHERE scope_key = ?",
                (now, scope_key),
            )

    def _ensure_admin(self, conn: sqlite3.Connection) -> sqlite3.Row:
        existing = conn.execute(
            "SELECT * FROM users WHERE role = 'admin' ORDER BY id LIMIT 1"
        ).fetchone()
        if existing is not None:
            return existing

        same_name = conn.execute(
            "SELECT * FROM users WHERE username = ?", (self.config.admin_username,)
        ).fetchone()
        if same_name is not None:
            conn.execute(
                "UPDATE users SET role = 'admin' WHERE id = ?", (same_name["id"],)
            )
            admin = conn.execute(
                "SELECT * FROM users WHERE id = ?", (same_name["id"],)
            ).fetchone()
        else:
            admin = self._insert_user(
                conn,
                username=self.config.admin_username,
                password=self.config.admin_password,
                nickname=self.config.admin_nickname,
                role="admin",
            )
        self._ensure_scope(conn, user_scope(admin["id"]), with_demo=True)
        return admin

    def _insert_user(
        self,
        conn: sqlite3.Connection,
        *,
        username: str,
        password: str,
        nickname: str | None,
        role: str,
    ) -> sqlite3.Row:
        now = utc_now_iso()
        try:
            cursor = conn.execute(
                """
                INSERT INTO users (username, password_hash, nickname, avatar_url, role, created_at)
                VALUES (?, ?, ?, NULL, ?, ?)
                """,
                (
                    username,
                    hash_password(password),
                    nickname or username,
                    role,
                    now,
                ),
            )
        except sqlite3.IntegrityError as exc:
            raise ApiError.conflict(f"用户名 {username} 已存在") from exc
        return conn.execute(
            "SELECT * FROM users WHERE id = ?", (cursor.lastrowid,)
        ).fetchone()

    def create_user(
        self,
        username: str,
        password: str,
        nickname: str | None = None,
        role: str = "user",
    ) -> dict[str, Any]:
        username = username.strip()
        if not USERNAME_RE.match(username):
            raise ApiError.bad_request("用户名需为 3–32 位字母、数字、下划线、点或短横线")
        if len(password) < 4:
            raise ApiError.bad_request("密码至少 4 位")
        if role not in {"admin", "user"}:
            raise ApiError.bad_request("role 只能是 admin 或 user")
        with self.db.open() as conn:
            row = self._insert_user(
                conn,
                username=username,
                password=password,
                nickname=nickname,
                role=role,
            )
            self._ensure_scope(conn, user_scope(row["id"]), with_demo=True)
        return self._user_json(row)

    # ------------------------------------------------------------------
    # 认证
    # ------------------------------------------------------------------

    def _migrate_legacy_admin(self, conn: sqlite3.Connection) -> None:
        """老库只有种子管理员 tv1314/tv1314 时，迁移成新的默认 admin/123456。"""
        if (
            self.config.admin_username != "admin"
            or self.config.admin_password != "123456"
        ):
            return
        rows = conn.execute("SELECT * FROM users").fetchall()
        if len(rows) != 1:
            return
        row = rows[0]
        if (
            row["role"] != "admin"
            or row["username"] != "tv1314"
            or not verify_password("tv1314", row["password_hash"])
        ):
            return
        conn.execute(
            "UPDATE users SET username = 'admin', password_hash = ? WHERE id = ?",
            (hash_password("123456"), row["id"]),
        )

    def update_account(self, token: str, payload: AccountUpdateIn) -> dict[str, Any]:
        """修改登录账号 / 密码；改密后其它会话失效，当前会话保留。"""
        user = self.authenticate(token)
        try:
            jti = decode_token(token, self.secret)["jti"]
        except TokenError as exc:
            raise ApiError.unauthorized("Token 无效或已过期") from exc

        with self.db.open() as conn:
            row = conn.execute(
                "SELECT * FROM users WHERE id = ?", (int(user["id"]),)
            ).fetchone()
            if row is None:
                raise ApiError.unauthorized("账号不存在")
            if not verify_password(payload.current_password, row["password_hash"]):
                raise ApiError.bad_request("当前密码不正确", "invalid_credentials")

            updates: dict[str, Any] = {}
            if payload.username is not None:
                username = payload.username.strip()
                if not USERNAME_RE.match(username):
                    raise ApiError.bad_request(
                        "账号需为 3–32 位字母、数字、下划线、点或短横线"
                    )
                exists = conn.execute(
                    "SELECT id FROM users WHERE username = ? AND id <> ?",
                    (username, row["id"]),
                ).fetchone()
                if exists is not None:
                    raise ApiError.conflict(f"账号 {username} 已被占用")
                updates["username"] = username
            if payload.password is not None:
                updates["password_hash"] = hash_password(payload.password)
            if not updates:
                raise ApiError.bad_request("没有要修改的内容")

            assignments = ", ".join(f"{key} = ?" for key in updates)
            conn.execute(
                f"UPDATE users SET {assignments} WHERE id = ?",
                (*updates.values(), row["id"]),
            )
            if payload.password is not None:
                conn.execute(
                    "UPDATE sessions SET revoked = 1 WHERE user_id = ? AND jti <> ?",
                    (row["id"], jti),
                )
            fresh = conn.execute(
                "SELECT * FROM users WHERE id = ?", (row["id"],)
            ).fetchone()
            return self._user_json(fresh)

    def set_password(self, username: str, password: str) -> None:
        if len(password) < 4:
            raise ApiError.bad_request("密码至少 4 位")
        with self.db.open() as conn:
            row = conn.execute(
                "SELECT id FROM users WHERE username = ?", (username.strip(),)
            ).fetchone()
            if row is None:
                raise ApiError.not_found(f"用户不存在: {username}")
            conn.execute(
                "UPDATE users SET password_hash = ? WHERE id = ?",
                (hash_password(password), row["id"]),
            )
            # 改密后旧 token 立即失效。
            conn.execute(
                "UPDATE sessions SET revoked = 1 WHERE user_id = ?", (row["id"],)
            )

    def list_users(self) -> list[dict[str, Any]]:
        with self.db.open() as conn:
            return [
                self._user_json(row)
                for row in conn.execute("SELECT * FROM users ORDER BY id")
            ]

    def login(self, username: str, password: str) -> dict[str, Any]:
        with self.db.open() as conn:
            row = conn.execute(
                "SELECT * FROM users WHERE username = ?", (username.strip(),)
            ).fetchone()
            if row is None or not verify_password(password, row["password_hash"]):
                raise ApiError(401, "invalid_credentials", "用户名或密码错误")

            jti = new_jti()
            token, expires = encode_token(
                row["id"], jti, self.secret, self.config.token_ttl_seconds
            )
            now = utc_now()
            conn.execute(
                """
                INSERT INTO sessions (jti, user_id, created_at, expires_at, revoked)
                VALUES (?, ?, ?, ?, 0)
                """,
                (
                    jti,
                    row["id"],
                    iso(now),
                    iso(datetime.fromtimestamp(expires, tz=timezone.utc)),
                ),
            )
            conn.execute(
                "DELETE FROM sessions WHERE revoked = 1 OR expires_at < ?",
                (iso(now),),
            )
            return {"token": token, "user": self._user_json(row)}

    def authenticate(self, token: str) -> dict[str, Any]:
        try:
            payload = decode_token(token, self.secret)
        except TokenError as exc:
            raise ApiError.unauthorized("Token 无效或已过期") from exc

        with self.db.open() as conn:
            session = conn.execute(
                "SELECT * FROM sessions WHERE jti = ?", (payload["jti"],)
            ).fetchone()
            if session is None or session["revoked"]:
                raise ApiError.unauthorized("登录状态已失效")
            expires = parse_iso(session["expires_at"])
            if expires is None or expires <= utc_now():
                raise ApiError.unauthorized("登录状态已过期")
            row = conn.execute(
                "SELECT * FROM users WHERE id = ?", (session["user_id"],)
            ).fetchone()
            if row is None:
                raise ApiError.unauthorized("账号不存在")
            return self._user_json(row)

    def logout(self, token: str) -> None:
        try:
            payload = decode_token(token, self.secret)
        except TokenError as exc:
            raise ApiError.unauthorized("Token 无效或已过期") from exc
        with self.db.open() as conn:
            conn.execute(
                "UPDATE sessions SET revoked = 1 WHERE jti = ?", (payload["jti"],)
            )

    @staticmethod
    def _user_json(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "id": int(row["id"]),
            "username": row["username"],
            "nickname": row["nickname"],
            "avatar_url": row["avatar_url"],
            "role": row["role"],
        }

    # ------------------------------------------------------------------
    # 搜索记录（按账号存，最多保留 20 条）
    # ------------------------------------------------------------------

    def add_search_history(self, user_id: int, query: str) -> dict[str, Any]:
        now = utc_now_iso()
        with self.db.open() as conn:
            conn.execute(
                """INSERT INTO search_history(user_id, query, hits, last_used_at)
                   VALUES (?, ?, 1, ?)
                   ON CONFLICT(user_id, query) DO UPDATE SET
                     hits = hits + 1,
                     last_used_at = excluded.last_used_at""",
                (user_id, query, now),
            )
            conn.execute(
                """DELETE FROM search_history
                   WHERE user_id = ? AND query NOT IN (
                     SELECT query FROM search_history
                     WHERE user_id = ? ORDER BY last_used_at DESC LIMIT 20
                   )""",
                (user_id, user_id),
            )
            row = conn.execute(
                "SELECT * FROM search_history WHERE user_id = ? AND query = ?",
                (user_id, query),
            ).fetchone()
        return self._search_json(row)

    def list_search_history(self, user_id: int, limit: int = 10) -> list[dict[str, Any]]:
        with self.db.open() as conn:
            rows = conn.execute(
                """SELECT * FROM search_history WHERE user_id = ?
                   ORDER BY last_used_at DESC LIMIT ?""",
                (user_id, limit),
            ).fetchall()
        return [self._search_json(row) for row in rows]

    def delete_search_history(self, user_id: int, query: str | None) -> None:
        with self.db.open() as conn:
            if query is None:
                conn.execute(
                    "DELETE FROM search_history WHERE user_id = ?", (user_id,)
                )
            else:
                conn.execute(
                    "DELETE FROM search_history WHERE user_id = ? AND query = ?",
                    (user_id, query),
                )

    @staticmethod
    def _search_json(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "query": row["query"],
            "hits": int(row["hits"]),
            "last_used_at": row["last_used_at"],
        }

    # ------------------------------------------------------------------
    # 设置
    # ------------------------------------------------------------------

    def _default_settings(self, nickname: str | None = None) -> dict[str, Any]:
        return {
            "light_mode": False,
            "show_date_pill": True,
            "show_search": True,
            "wallpaper_index": 0,
            "custom_wallpaper_url": None,
            "wallpaper_fit": "cover",
            "wallpaper_blur": 0,
            "nickname": nickname or self.config.admin_nickname,
            "avatar_index": 0,
            "avatar_image": None,
            "search_engine": "bing",
        }

    def get_settings(self, scope_key: str, nickname: str | None = None) -> dict[str, Any]:
        defaults = self._default_settings(nickname)
        with self.db.open() as conn:
            row = conn.execute(
                "SELECT * FROM settings WHERE scope_key = ?", (scope_key,)
            ).fetchone()
            if row is None:
                now = utc_now_iso()
                conn.execute(
                    "INSERT INTO settings (scope_key, data, updated_at) VALUES (?, ?, ?)",
                    (scope_key, dump_json(defaults), now),
                )
                return {**defaults, "updated_at": now}
            stored = load_json(row["data"], {})
            merged = {**defaults, **(stored if isinstance(stored, dict) else {})}
            return {**merged, "updated_at": row["updated_at"]}

    def put_settings(self, scope_key: str, payload: SettingsIn) -> dict[str, Any]:
        data = payload.to_json()
        now = utc_now_iso()
        with self.db.open() as conn:
            conn.execute(
                """
                INSERT INTO settings (scope_key, data, updated_at) VALUES (?, ?, ?)
                ON CONFLICT(scope_key) DO UPDATE
                  SET data = excluded.data, updated_at = excluded.updated_at
                """,
                (scope_key, dump_json(data), now),
            )
        return {**data, "updated_at": now}

    # ------------------------------------------------------------------
    # 桌面读取
    # ------------------------------------------------------------------

    def get_desktop(self, scope_key: str) -> dict[str, Any]:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            row = conn.execute(
                "SELECT * FROM desktops WHERE scope_key = ?", (scope_key,)
            ).fetchone()
            last_page = conn.execute(
                """
                SELECT MAX(page) AS last FROM (
                  SELECT page FROM blocks WHERE scope_key = ?
                  UNION ALL
                  SELECT page FROM notes WHERE scope_key = ?
                )
                """,
                (scope_key, scope_key),
            ).fetchone()["last"]
            if last_page is not None:
                self._ensure_pages(conn, scope_key, int(last_page))

            pages = [
                int(item["page_index"])
                for item in conn.execute(
                    "SELECT page_index FROM pages WHERE scope_key = ? ORDER BY page_index",
                    (scope_key,),
                )
            ]
            blocks = [
                self._block_json(item)
                for item in conn.execute(
                    "SELECT * FROM blocks WHERE scope_key = ? ORDER BY page, ord",
                    (scope_key,),
                )
            ]
            notes = [
                self._note_json(item)
                for item in conn.execute(
                    "SELECT * FROM notes WHERE scope_key = ? ORDER BY page, z, ord",
                    (scope_key,),
                )
            ]
            updated_at = row["updated_at"]
        return {
            "scope": scope_name(scope_key),
            "columns": int(row["columns"]),
            "revision": int(row["revision"]),
            "pages": [{"index": index} for index in pages],
            "blocks": blocks,
            "notes": notes,
            "updated_at": updated_at,
        }

    # ------------------------------------------------------------------
    # 布局
    # ------------------------------------------------------------------

    def save_layout(self, scope_key: str, payload: LayoutSaveIn) -> int:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            rows = {
                row["id"]: row
                for row in conn.execute(
                    "SELECT * FROM blocks WHERE scope_key = ?", (scope_key,)
                )
            }
            missing = [block.id for block in payload.blocks if block.id not in rows]
            if missing:
                raise ApiError.not_found(f"块不存在: {missing[0]}")

            self._ensure_pages(
                conn, scope_key, max(block.page for block in payload.blocks)
            )
            for block in payload.blocks:
                current = load_json(rows[block.id]["layouts"], {})
                if not isinstance(current, dict):
                    current = {}
                try:
                    layouts = normalize_layouts(current)
                except ValueError:
                    layouts = {}
                layouts[str(payload.columns)] = [block.x, block.y, block.w, block.h]
                conn.execute(
                    """
                    UPDATE blocks
                       SET page = ?, x = ?, y = ?, w = ?, h = ?, layouts = ?
                     WHERE scope_key = ? AND id = ?
                    """,
                    (
                        block.page,
                        block.x,
                        block.y,
                        block.w,
                        block.h,
                        dump_json(layouts),
                        scope_key,
                        block.id,
                    ),
                )
            conn.execute(
                "UPDATE desktops SET columns = ?, updated_at = ?, revision = revision + 1 "
                "WHERE scope_key = ?",
                (payload.columns, utc_now_iso(), scope_key),
            )
        return len(payload.blocks)

    def replace_desktop(self, scope_key: str, payload: DesktopSaveIn) -> dict[str, Any]:
        """整份覆盖保存：页数、块、便签一次性替换（前端防抖后提交）。"""
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            current = conn.execute(
                "SELECT revision FROM desktops WHERE scope_key = ?", (scope_key,)
            ).fetchone()
            if (
                payload.base_revision is not None
                and payload.base_revision != int(current["revision"])
            ):
                raise ApiError.conflict("桌面已在其他窗口更新，请刷新后再试")

            taken: set[str] = set()
            block_ids: set[str] = set()
            for block in payload.blocks:
                if not block.id:
                    raise ApiError.bad_request("整份保存要求每个块都带 id")
                if block.id in block_ids:
                    raise ApiError.bad_request(f"块 id 重复: {block.id}")
                block_ids.add(block.id)
                taken.add(block.id)
                if block.kind == "icon" and block.item is not None:
                    self._collect_item_ids(block.item.to_json(), taken)

            note_ids: set[str] = set()
            for note in payload.notes:
                if not note.id:
                    raise ApiError.bad_request("整份保存要求每张便签都带 id")
                if note.id in note_ids:
                    raise ApiError.bad_request(f"便签 id 重复: {note.id}")
                note_ids.add(note.id)
                taken.add(note.id)

            page_count = max(1, len(payload.pages))
            for page in payload.pages:
                page_count = max(page_count, page.index + 1)
            for block in payload.blocks:
                page_count = max(page_count, block.page + 1)
            for note in payload.notes:
                page_count = max(page_count, note.page + 1)

            conn.execute("DELETE FROM blocks WHERE scope_key = ?", (scope_key,))
            conn.execute("DELETE FROM notes WHERE scope_key = ?", (scope_key,))
            conn.execute("DELETE FROM pages WHERE scope_key = ?", (scope_key,))
            for index in range(page_count):
                conn.execute(
                    "INSERT INTO pages (scope_key, page_index) VALUES (?, ?)",
                    (scope_key, index),
                )

            for order, block in enumerate(payload.blocks, start=1):
                item_json: str | None = None
                if block.kind == "icon":
                    if block.item is None:
                        raise ApiError.bad_request(f"块 {block.id} 缺少 item")
                    item = block.item.to_json()
                    if not item["id"]:
                        item["id"] = self._unique_id(conn, scope_key, "item", taken)
                    item_json = dump_json(item)
                conn.execute(
                    """
                    INSERT INTO blocks
                      (scope_key, id, page, kind, x, y, w, h, layouts, item, widget_type, config, ord)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        scope_key,
                        block.id,
                        block.page,
                        block.kind,
                        block.x,
                        block.y,
                        block.w,
                        block.h,
                        dump_json(normalize_layouts(block.layouts)),
                        item_json,
                        block.widget_type if block.kind == "widget" else None,
                        dump_json(self._coerce_config(block.config)),
                        order,
                    ),
                )

            for order, note in enumerate(payload.notes, start=1):
                conn.execute(
                    """
                    INSERT INTO notes
                      (scope_key, id, page, x, y, w, h, title, text, color_index, font_size, locked, z, layouts, ord)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        scope_key,
                        note.id,
                        note.page,
                        note.x,
                        note.y,
                        note.w,
                        note.h,
                        note.title,
                        note.text,
                        note.color_index,
                        note.font_size,
                        1 if note.locked else 0,
                        note.z if note.z is not None else order,
                        dump_json(note.layouts),
                        order,
                    ),
                )

            conn.execute(
                "UPDATE desktops SET columns = ?, updated_at = ?, revision = revision + 1 "
                "WHERE scope_key = ?",
                (payload.columns, utc_now_iso(), scope_key),
            )
        return self.get_desktop(scope_key)

    # ------------------------------------------------------------------
    # 块
    # ------------------------------------------------------------------

    def create_block(self, scope_key: str, payload: BlockIn) -> dict[str, Any]:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            taken = self._taken_ids(conn, scope_key)
            prefix = "icon" if payload.kind == "icon" else "widget"
            if payload.id is None:
                block_id = self._unique_id(conn, scope_key, prefix, taken)
            else:
                block_id = payload.id
                if block_id in taken:
                    raise ApiError.conflict(f"块 id 已存在: {block_id}")

            item_json: str | None = None
            if payload.kind == "icon":
                assert payload.item is not None
                item = payload.item.to_json()
                if not item["id"]:
                    item["id"] = self._unique_id(conn, scope_key, "item", taken)
                item_json = dump_json(item)

            self._ensure_pages(conn, scope_key, payload.page)
            layouts = normalize_layouts(payload.layouts)
            ord_value = self._next_ord(conn, scope_key, "blocks")
            try:
                conn.execute(
                    """
                    INSERT INTO blocks
                      (scope_key, id, page, kind, x, y, w, h, layouts, item, widget_type, config, ord)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        scope_key,
                        block_id,
                        payload.page,
                        payload.kind,
                        payload.x,
                        payload.y,
                        payload.w,
                        payload.h,
                        dump_json(layouts),
                        item_json,
                        payload.widget_type if payload.kind == "widget" else None,
                        dump_json(self._coerce_config(payload.config)),
                        ord_value,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                raise ApiError.conflict(f"块写入冲突: {exc}") from exc

            row = conn.execute(
                "SELECT * FROM blocks WHERE scope_key = ? AND id = ?",
                (scope_key, block_id),
            ).fetchone()
            self._touch(conn, scope_key)
            return self._block_json(row)

    def update_block(
        self, scope_key: str, block_id: str, patch: BlockPatch
    ) -> dict[str, Any]:
        with self.db.open() as conn:
            row = self._require_block(conn, scope_key, block_id)
            fields = patch.model_fields_set
            updates: dict[str, Any] = {}

            if "page" in fields and patch.page is not None:
                self._ensure_pages(conn, scope_key, patch.page)
                updates["page"] = patch.page
            for key in ("x", "y", "w", "h"):
                value = getattr(patch, key)
                if key in fields and value is not None:
                    updates[key] = value
            if "layouts" in fields and patch.layouts is not None:
                updates["layouts"] = dump_json(normalize_layouts(patch.layouts))
            if "item" in fields and patch.item is not None:
                if row["kind"] != "icon":
                    raise ApiError.bad_request("只有 kind=icon 的块可以设置 item")
                taken = self._taken_ids(conn, scope_key)
                item = patch.item.to_json()
                if not item["id"]:
                    item["id"] = self._unique_id(conn, scope_key, "item", taken)
                updates["item"] = dump_json(item)
            if "widget_type" in fields and patch.widget_type is not None:
                if row["kind"] != "widget":
                    raise ApiError.bad_request("只有 kind=widget 的块可以设置 widget_type")
                updates["widget_type"] = patch.widget_type
            if "config" in fields and patch.config is not None:
                updates["config"] = dump_json(self._coerce_config(patch.config))

            if updates:
                assignments = ", ".join(f"{key} = ?" for key in updates)
                conn.execute(
                    f"UPDATE blocks SET {assignments} WHERE scope_key = ? AND id = ?",
                    (*updates.values(), scope_key, block_id),
                )
            self._touch(conn, scope_key)
            row = self._require_block(conn, scope_key, block_id)
            return self._block_json(row)

    def delete_block(self, scope_key: str, block_id: str) -> None:
        with self.db.open() as conn:
            self._require_block(conn, scope_key, block_id)
            conn.execute(
                "DELETE FROM blocks WHERE scope_key = ? AND id = ?",
                (scope_key, block_id),
            )
            self._touch(conn, scope_key)

    def merge_blocks(
        self,
        scope_key: str,
        target_id: str,
        member_ids: Iterable[str],
        name: str | None = None,
    ) -> dict[str, Any]:
        unique_members = [mid for mid in dict.fromkeys(member_ids) if mid != target_id]
        if not unique_members:
            raise ApiError.bad_request("member_ids 不能为空（且不能只包含目标块）")

        with self.db.open() as conn:
            target = self._require_block(conn, scope_key, target_id)
            if target["kind"] != "icon":
                raise ApiError.bad_request("只有图标块可以合并成文件夹")
            target_item = load_json(target["item"], {})
            if not isinstance(target_item, dict):
                raise ApiError.bad_request("目标块缺少 item")

            members: list[sqlite3.Row] = []
            for member_id in unique_members:
                member = self._require_block(conn, scope_key, member_id)
                if member["kind"] != "icon":
                    raise ApiError.bad_request(f"块 {member_id} 不是图标块")
                if member["page"] != target["page"]:
                    raise ApiError.bad_request("只能合并同一页的图标")
                members.append(member)

            member_items: list[dict[str, Any]] = []
            for member in members:
                item = load_json(member["item"], {})
                if not isinstance(item, dict):
                    raise ApiError.bad_request(f"块 {member['id']} 缺少 item")
                if item.get("kind") == "folder":
                    raise ApiError.bad_request("文件夹不能嵌套")
                member_items.append(item)

            if target_item.get("kind") == "folder":
                children = list(target_item.get("children") or [])
                children.extend(member_items)
                folder = {**target_item, "children": children}
            else:
                taken = self._taken_ids(conn, scope_key)
                folder = {
                    "id": self._unique_id(conn, scope_key, "item", taken),
                    "name": (name or "新建文件夹").strip() or "新建文件夹",
                    "url": "",
                    "kind": "folder",
                    "icon_mode": "material",
                    "icon_url": None,
                    "color": 0xFF64D2FF,
                    "open_mode": "newTab",
                    "app_key": None,
                    "children": [target_item, *member_items],
                }

            conn.execute(
                "UPDATE blocks SET item = ? WHERE scope_key = ? AND id = ?",
                (dump_json(folder), scope_key, target_id),
            )
            conn.execute(
                "DELETE FROM blocks WHERE scope_key = ? AND id IN ({})".format(
                    ",".join("?" for _ in members)
                ),
                (scope_key, *(member["id"] for member in members)),
            )
            self._touch(conn, scope_key)
            row = self._require_block(conn, scope_key, target_id)
            return self._block_json(row)

    def split_block(self, scope_key: str, block_id: str) -> list[dict[str, Any]]:
        with self.db.open() as conn:
            row = self._require_block(conn, scope_key, block_id)
            if row["kind"] != "icon":
                raise ApiError.bad_request("只有图标块可以解散")
            item = load_json(row["item"], {})
            if not isinstance(item, dict) or item.get("kind") != "folder":
                raise ApiError.bad_request("该图标不是文件夹")

            desktop = conn.execute(
                "SELECT columns FROM desktops WHERE scope_key = ?", (scope_key,)
            ).fetchone()
            columns = int(desktop["columns"]) if desktop else 12
            occupied = self._occupied_cells(conn, scope_key, int(row["page"]), block_id)
            taken = self._taken_ids(conn, scope_key)
            taken.discard(block_id)

            cursor_col = int(row["x"])
            cursor_row = int(row["y"])
            created: list[dict[str, Any]] = []
            for child in item.get("children") or []:
                if not isinstance(child, dict):
                    continue
                cursor_col, cursor_row = self._next_free_cell(
                    occupied, columns, cursor_col, cursor_row
                )
                occupied.add((cursor_col, cursor_row))
                if not child.get("id"):
                    child["id"] = self._unique_id(conn, scope_key, "item", taken)
                new_block_id = self._unique_id(conn, scope_key, "icon", taken)
                ord_value = self._next_ord(conn, scope_key, "blocks")
                conn.execute(
                    """
                    INSERT INTO blocks
                      (scope_key, id, page, kind, x, y, w, h, layouts, item, widget_type, config, ord)
                    VALUES (?, ?, ?, 'icon', ?, ?, 1, 1, ?, ?, NULL, '{}', ?)
                    """,
                    (
                        scope_key,
                        new_block_id,
                        int(row["page"]),
                        cursor_col,
                        cursor_row,
                        dump_json({str(columns): [cursor_col, cursor_row, 1, 1]}),
                        dump_json(child),
                        ord_value,
                    ),
                )
                created.append(
                    self._block_json(
                        conn.execute(
                            "SELECT * FROM blocks WHERE scope_key = ? AND id = ?",
                            (scope_key, new_block_id),
                        ).fetchone()
                    )
                )

            conn.execute(
                "DELETE FROM blocks WHERE scope_key = ? AND id = ?",
                (scope_key, block_id),
            )
            self._touch(conn, scope_key)
            return created

    # ------------------------------------------------------------------
    # 页
    # ------------------------------------------------------------------

    def add_page(self, scope_key: str) -> dict[str, Any]:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            row = conn.execute(
                "SELECT COALESCE(MAX(page_index), -1) + 1 AS next FROM pages WHERE scope_key = ?",
                (scope_key,),
            ).fetchone()
            index = int(row["next"])
            conn.execute(
                "INSERT INTO pages (scope_key, page_index) VALUES (?, ?)",
                (scope_key, index),
            )
            self._touch(conn, scope_key)
        return {"index": index}

    def delete_page(self, scope_key: str, index: int) -> None:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            indices = [
                int(row["page_index"])
                for row in conn.execute(
                    "SELECT page_index FROM pages WHERE scope_key = ? ORDER BY page_index",
                    (scope_key,),
                )
            ]
            if index not in indices:
                raise ApiError.not_found(f"页 {index} 不存在")
            if len(indices) <= 1:
                raise ApiError.conflict("只剩一页时不能删除")
            busy = conn.execute(
                "SELECT (SELECT COUNT(*) FROM blocks WHERE scope_key = ? AND page = ?) "
                "     + (SELECT COUNT(*) FROM notes WHERE scope_key = ? AND page = ?) AS n",
                (scope_key, index, scope_key, index),
            ).fetchone()["n"]
            if int(busy) > 0:
                raise ApiError.conflict("当前页还有图标、卡片或便签，先清空再删除")

            remaining = [value for value in indices if value != index]
            conn.execute("DELETE FROM pages WHERE scope_key = ?", (scope_key,))
            for new_index, _old_index in enumerate(remaining):
                conn.execute(
                    "INSERT INTO pages (scope_key, page_index) VALUES (?, ?)",
                    (scope_key, new_index),
                )
            conn.execute(
                "DELETE FROM blocks WHERE scope_key = ? AND page = ?",
                (scope_key, index),
            )
            conn.execute(
                "DELETE FROM notes WHERE scope_key = ? AND page = ?",
                (scope_key, index),
            )
            conn.execute(
                "UPDATE blocks SET page = page - 1 WHERE scope_key = ? AND page > ?",
                (scope_key, index),
            )
            conn.execute(
                "UPDATE notes SET page = page - 1 WHERE scope_key = ? AND page > ?",
                (scope_key, index),
            )
            self._touch(conn, scope_key)

    # ------------------------------------------------------------------
    # 便签
    # ------------------------------------------------------------------

    def create_note(self, scope_key: str, payload: NoteIn) -> dict[str, Any]:
        with self.db.open() as conn:
            self._ensure_scope(conn, scope_key)
            self._ensure_pages(conn, scope_key, payload.page)
            taken = self._taken_ids(conn, scope_key)
            if payload.id is None:
                note_id = self._unique_id(conn, scope_key, "note", taken)
            else:
                note_id = payload.id
                if note_id in taken:
                    raise ApiError.conflict(f"便签 id 已存在: {note_id}")
            z = payload.z
            if z is None:
                row = conn.execute(
                    "SELECT COALESCE(MAX(z), 0) + 1 AS next FROM notes WHERE scope_key = ?",
                    (scope_key,),
                ).fetchone()
                z = int(row["next"])
            ord_value = self._next_ord(conn, scope_key, "notes")
            try:
                conn.execute(
                    """
                    INSERT INTO notes
                      (scope_key, id, page, x, y, w, h, title, text, color_index, font_size, locked, z, layouts, ord)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        scope_key,
                        note_id,
                        payload.page,
                        payload.x,
                        payload.y,
                        payload.w,
                        payload.h,
                        payload.title,
                        payload.text,
                        payload.color_index,
                        payload.font_size,
                        1 if payload.locked else 0,
                        z,
                        dump_json(payload.layouts),
                        ord_value,
                    ),
                )
            except sqlite3.IntegrityError as exc:
                raise ApiError.conflict(f"便签写入冲突: {exc}") from exc
            row = conn.execute(
                "SELECT * FROM notes WHERE scope_key = ? AND id = ?",
                (scope_key, note_id),
            ).fetchone()
            self._touch(conn, scope_key)
            return self._note_json(row)

    def update_note(
        self, scope_key: str, note_id: str, patch: NotePatch
    ) -> dict[str, Any]:
        with self.db.open() as conn:
            row = conn.execute(
                "SELECT * FROM notes WHERE scope_key = ? AND id = ?",
                (scope_key, note_id),
            ).fetchone()
            if row is None:
                raise ApiError.not_found(f"便签不存在: {note_id}")

            fields = patch.model_fields_set
            updates: dict[str, Any] = {}
            if "page" in fields and patch.page is not None:
                self._ensure_pages(conn, scope_key, patch.page)
                updates["page"] = patch.page
            for key in ("x", "y", "w", "h", "title", "text", "font_size", "z"):
                value = getattr(patch, key)
                if key in fields and value is not None:
                    updates[key] = value
            if "color_index" in fields and patch.color_index is not None:
                updates["color_index"] = patch.color_index
            if "locked" in fields and patch.locked is not None:
                updates["locked"] = 1 if patch.locked else 0
            if "layouts" in fields and patch.layouts is not None:
                updates["layouts"] = dump_json(patch.layouts)

            if updates:
                assignments = ", ".join(f"{key} = ?" for key in updates)
                conn.execute(
                    f"UPDATE notes SET {assignments} WHERE scope_key = ? AND id = ?",
                    (*updates.values(), scope_key, note_id),
                )
            self._touch(conn, scope_key)
            row = conn.execute(
                "SELECT * FROM notes WHERE scope_key = ? AND id = ?",
                (scope_key, note_id),
            ).fetchone()
            return self._note_json(row)

    def delete_note(self, scope_key: str, note_id: str) -> None:
        with self.db.open() as conn:
            row = conn.execute(
                "SELECT id FROM notes WHERE scope_key = ? AND id = ?",
                (scope_key, note_id),
            ).fetchone()
            if row is None:
                raise ApiError.not_found(f"便签不存在: {note_id}")
            conn.execute(
                "DELETE FROM notes WHERE scope_key = ? AND id = ?",
                (scope_key, note_id),
            )
            self._touch(conn, scope_key)

    # ------------------------------------------------------------------
    # 上传
    # ------------------------------------------------------------------

    def record_upload(
        self,
        *,
        user_id: int | None,
        scope: str,
        purpose: str,
        rel_path: str,
        mime: str,
        size: int,
        width: int | None,
        height: int | None,
    ) -> None:
        with self.db.open() as conn:
            conn.execute(
                """
                INSERT INTO uploads
                  (id, user_id, scope, purpose, rel_path, mime, bytes, width, height, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    secrets.token_hex(12),
                    user_id,
                    scope,
                    purpose,
                    rel_path,
                    mime,
                    size,
                    width,
                    height,
                    utc_now_iso(),
                ),
            )

    # ------------------------------------------------------------------
    # 内部工具
    # ------------------------------------------------------------------

    def _ensure_scope(
        self, conn: sqlite3.Connection, scope_key: str, *, with_demo: bool = False
    ) -> bool:
        row = conn.execute(
            "SELECT 1 FROM desktops WHERE scope_key = ?", (scope_key,)
        ).fetchone()
        if row is not None:
            return False

        now = utc_now_iso()
        conn.execute(
            "INSERT INTO desktops (scope_key, columns, updated_at) VALUES (?, 12, ?)",
            (scope_key, now),
        )
        conn.execute(
            "INSERT INTO pages (scope_key, page_index) VALUES (?, 0)", (scope_key,)
        )
        conn.execute(
            "INSERT INTO pages (scope_key, page_index) VALUES (?, 1)", (scope_key,)
        )
        if with_demo and self.config.seed_demo:
            taken = self._taken_ids(conn, scope_key)
            seed.apply_demo(
                conn,
                scope_key,
                lambda prefix: self._unique_id(conn, scope_key, prefix, taken),
            )
        return True

    def _ensure_pages(self, conn: sqlite3.Connection, scope_key: str, last: int) -> None:
        if last < 0:
            return
        existing = {
            int(row["page_index"])
            for row in conn.execute(
                "SELECT page_index FROM pages WHERE scope_key = ?", (scope_key,)
            )
        }
        for index in range(last + 1):
            if index not in existing:
                conn.execute(
                    "INSERT INTO pages (scope_key, page_index) VALUES (?, ?)",
                    (scope_key, index),
                )

    def _touch(self, conn: sqlite3.Connection, scope_key: str) -> None:
        conn.execute(
            "UPDATE desktops SET updated_at = ?, revision = revision + 1 "
            "WHERE scope_key = ?",
            (utc_now_iso(), scope_key),
        )

    def _require_block(
        self, conn: sqlite3.Connection, scope_key: str, block_id: str
    ) -> sqlite3.Row:
        row = conn.execute(
            "SELECT * FROM blocks WHERE scope_key = ? AND id = ?",
            (scope_key, block_id),
        ).fetchone()
        if row is None:
            raise ApiError.not_found(f"块不存在: {block_id}")
        return row

    def _next_ord(self, conn: sqlite3.Connection, scope_key: str, table: str) -> int:
        if table not in {"blocks", "notes"}:
            raise ValueError(table)
        row = conn.execute(
            f"SELECT COALESCE(MAX(ord), 0) + 1 AS next FROM {table} WHERE scope_key = ?",
            (scope_key,),
        ).fetchone()
        return int(row["next"])

    def _taken_ids(self, conn: sqlite3.Connection, scope_key: str) -> set[str]:
        taken: set[str] = set()
        for row in conn.execute(
            "SELECT id, item FROM blocks WHERE scope_key = ?", (scope_key,)
        ):
            taken.add(row["id"])
            item = load_json(row["item"], None)
            if isinstance(item, dict):
                self._collect_item_ids(item, taken)
        for row in conn.execute(
            "SELECT id FROM notes WHERE scope_key = ?", (scope_key,)
        ):
            taken.add(row["id"])
        return taken

    def _collect_item_ids(self, item: dict[str, Any], taken: set[str]) -> None:
        item_id = item.get("id")
        if isinstance(item_id, str):
            taken.add(item_id)
        for child in item.get("children") or []:
            if isinstance(child, dict):
                self._collect_item_ids(child, taken)

    def _unique_id(
        self,
        conn: sqlite3.Connection,
        scope_key: str,
        prefix: str,
        taken: set[str],
    ) -> str:
        row = conn.execute(
            "SELECT value FROM counters WHERE scope_key = ? AND prefix = ?",
            (scope_key, prefix),
        ).fetchone()
        value = int(row["value"]) if row else 1000
        while f"{prefix}-{value}" in taken:
            value += 1
        candidate = f"{prefix}-{value}"
        conn.execute(
            """
            INSERT INTO counters (scope_key, prefix, value) VALUES (?, ?, ?)
            ON CONFLICT(scope_key, prefix) DO UPDATE SET value = excluded.value
            """,
            (scope_key, prefix, value + 1),
        )
        taken.add(candidate)
        return candidate

    def _occupied_cells(
        self, conn: sqlite3.Connection, scope_key: str, page: int, skip_id: str
    ) -> set[tuple[int, int]]:
        cells: set[tuple[int, int]] = set()
        for row in conn.execute(
            "SELECT * FROM blocks WHERE scope_key = ? AND page = ? AND id <> ?",
            (scope_key, page, skip_id),
        ):
            for dx in range(int(row["w"])):
                for dy in range(int(row["h"])):
                    cells.add((int(row["x"]) + dx, int(row["y"]) + dy))
        return cells

    def _next_free_cell(
        self,
        occupied: set[tuple[int, int]],
        columns: int,
        start_col: int,
        start_row: int,
    ) -> tuple[int, int]:
        col = max(0, start_col)
        row = max(0, start_row)
        for _ in range(1_000_000):
            if col >= columns:
                col = 0
                row += 1
            if (col, row) not in occupied:
                return col, row
            col += 1
        raise ApiError.conflict("找不到空位")

    @staticmethod
    def _coerce_config(raw: dict[str, Any] | None) -> dict[str, str]:
        if not raw:
            return {}
        return {
            str(key): "" if value is None else str(value)
            for key, value in raw.items()
        }

    @staticmethod
    def _block_json(row: sqlite3.Row) -> dict[str, Any]:
        layouts = load_json(row["layouts"], {})
        data: dict[str, Any] = {
            "id": row["id"],
            "page": int(row["page"]),
            "kind": row["kind"],
            "x": int(row["x"]),
            "y": int(row["y"]),
            "w": int(row["w"]),
            "h": int(row["h"]),
            "layouts": layouts if isinstance(layouts, dict) else {},
        }
        if row["kind"] == "icon":
            item = load_json(row["item"], {})
            data["item"] = item if isinstance(item, dict) else {}
        else:
            config = load_json(row["config"], {})
            data["widget_type"] = row["widget_type"]
            data["config"] = config if isinstance(config, dict) else {}
        return data

    @staticmethod
    def _note_json(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "id": row["id"],
            "page": int(row["page"]),
            "x": float(row["x"]),
            "y": float(row["y"]),
            "w": float(row["w"]),
            "h": float(row["h"]),
            "title": row["title"],
            "text": row["text"],
            "color_index": int(row["color_index"]),
            "font_size": float(row["font_size"]),
            "locked": bool(row["locked"]),
            "z": int(row["z"]),
            "layouts": load_json(row["layouts"], {}),
        }
