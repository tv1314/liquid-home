"""演示数据：内容与 `lib/data/repository.dart` 的 `_seed()` 保持一致。

只在某个作用域的桌面第一次创建时写入，之后即使删空也不会再补。
"""

from __future__ import annotations

import sqlite3
from typing import Any, Callable

from .util import dump_json

NewId = Callable[[str], str]

FOLDER_COLOR = 0xFF64D2FF

PAGE0_ICONS: list[tuple[int, int, str, str, int, str, str | None]] = [
    (0, 0, "飞牛 NAS", "http://192.168.1.10:5666", 0xFF4F8CFF, "link", None),
    (1, 0, "路由器", "http://192.168.1.1", 0xFF2DD4BF, "link", None),
    (2, 0, "Jellyfin", "http://192.168.1.10:8096", 0xFFA855F7, "link", None),
    (3, 0, "相册", "http://192.168.1.10:5666", 0xFFF472B6, "link", None),
    (4, 0, "下载", "http://192.168.1.10:5666", 0xFF38BDF8, "link", None),
    (5, 0, "GitHub", "https://github.com", 0xFF8B949E, "link", None),
    (6, 0, "Notion", "https://notion.so", 0xFFB4BCC8, "link", None),
    (7, 0, "Figma", "https://figma.com", 0xFFF97316, "link", None),
    (0, 1, "语雀", "https://yuque.com", 0xFF22C55E, "link", None),
    (1, 1, "邮件", "https://mail.google.com", 0xFFEF4444, "link", None),
    (2, 1, "哔哩哔哩", "https://bilibili.com", 0xFFFB7299, "link", None),
    (3, 1, "YouTube", "https://youtube.com", 0xFFFF0033, "link", None),
    (4, 1, "Spotify", "https://open.spotify.com", 0xFF1DB954, "link", None),
    (5, 1, "Steam", "https://store.steampowered.com", 0xFF66C0F4, "link", None),
    (6, 1, "ChatGPT", "https://chatgpt.com", 0xFF10A37F, "link", None),
    (7, 1, "计算器", "", 0xFFFF9F0A, "app", "calculator"),
    (0, 2, "终端", "http://192.168.1.10:5666", 0xFF4ADE80, "link", None),
    (2, 2, "知乎", "https://zhihu.com", 0xFF0A84FF, "link", None),
    (3, 2, "Telegram", "https://telegram.org", 0xFF2AABEE, "link", None),
    (4, 2, "少数派", "https://sspai.com", 0xFFFF5252, "link", None),
    (5, 2, "V2EX", "https://v2ex.com", 0xFF778087, "link", None),
    (6, 2, "飞书", "https://feishu.cn", 0xFF3370FF, "link", None),
    (7, 2, "坚果云", "https://jianguoyun.com", 0xFF23A3FF, "link", None),
    (0, 3, "百度网盘", "https://pan.baidu.com", 0xFF06A7FF, "link", None),
    (1, 3, "阿里云盘", "https://aliyundrive.com", 0xFF7B61FF, "link", None),
    (2, 3, "网易云音乐", "https://music.163.com", 0xFFE60026, "link", None),
    (3, 3, "淘宝", "https://taobao.com", 0xFFFF5000, "link", None),
    (4, 3, "京东", "https://jd.com", 0xFFE1251B, "link", None),
    (5, 3, "豆瓣", "https://douban.com", 0xFF2E963B, "link", None),
    (6, 3, "微博", "https://weibo.com", 0xFFE6162D, "link", None),
    (7, 3, "小红书", "https://xiaohongshu.com", 0xFFFF2442, "link", None),
]

PAGE1_ICONS: list[tuple[int, int, str, str, int]] = [
    (0, 0, "百度网盘", "https://pan.baidu.com", 0xFF06A7FF),
    (1, 0, "阿里云盘", "https://aliyundrive.com", 0xFF7B61FF),
    (2, 0, "网易云音乐", "https://music.163.com", 0xFFE60026),
    (3, 0, "淘宝", "https://taobao.com", 0xFFFF5000),
    (4, 0, "京东", "https://jd.com", 0xFFE1251B),
    (5, 0, "豆瓣", "https://douban.com", 0xFF2E963B),
    (6, 0, "微博", "https://weibo.com", 0xFFE6162D),
    (7, 0, "小红书", "https://xiaohongshu.com", 0xFFFF2442),
]


def apply_demo(conn: sqlite3.Connection, scope_key: str, new_id: NewId) -> None:
    """把一个作用域填成演示桌面（2 页、32 个图标 + 文件夹、4 张卡片、2 张便签）。"""

    def item(
        name: str,
        url: str = "",
        color: int = 0xFF5B6CFF,
        kind: str = "link",
        app_key: str | None = None,
        children: list[dict[str, Any]] | None = None,
    ) -> dict[str, Any]:
        return {
            "id": new_id("item"),
            "name": name,
            "url": url,
            "kind": kind,
            "icon_mode": "material",
            "icon_url": None,
            "color": color,
            "open_mode": "newTab",
            "app_key": app_key,
            "children": children or [],
        }

    def put_block(
        page: int,
        x: int,
        y: int,
        w: int,
        h: int,
        *,
        item_json: dict[str, Any] | None = None,
        widget_type: str | None = None,
        config: dict[str, Any] | None = None,
    ) -> None:
        kind = "icon" if item_json is not None else "widget"
        block_id = new_id(kind)
        layouts = dump_json({"12": [x, y, w, h]})
        conn.execute(
            """
            INSERT INTO blocks
              (scope_key, id, page, kind, x, y, w, h, layouts, item, widget_type, config, ord)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                scope_key,
                block_id,
                page,
                kind,
                x,
                y,
                w,
                h,
                layouts,
                dump_json(item_json) if item_json is not None else None,
                widget_type,
                dump_json(config or {}),
                _next_ord(conn, scope_key),
            ),
        )

    def put_note(
        page: int,
        x: float,
        y: float,
        w: float,
        h: float,
        title: str,
        text: str,
        color_index: int,
        font_size: float,
        z: int,
    ) -> None:
        conn.execute(
            """
            INSERT INTO notes
              (scope_key, id, page, x, y, w, h, title, text, color_index, font_size, locked, z, ord)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
            """,
            (
                scope_key,
                new_id("note"),
                page,
                x,
                y,
                w,
                h,
                title,
                text,
                color_index,
                font_size,
                z,
                _next_ord(conn, scope_key, "notes"),
            ),
        )

    # ---- 第 1 页 ----
    for x, y, name, url, color, kind, app_key in PAGE0_ICONS:
        put_block(0, x, y, 1, 1, item_json=item(name, url, color, kind, app_key))

    put_block(
        0,
        1,
        2,
        1,
        1,
        item_json=item(
            "开发",
            "",
            FOLDER_COLOR,
            "folder",
            None,
            [
                item("GitHub", "https://github.com", 0xFF8B949E),
                item("Notion", "https://notion.so", 0xFFB4BCC8),
                item("Figma", "https://figma.com", 0xFFF97316),
            ],
        ),
    )

    put_block(0, 8, 0, 2, 1, widget_type="clock")
    put_block(0, 10, 0, 2, 1, widget_type="weather", config={"city": "上海"})
    put_block(0, 8, 2, 2, 2, widget_type="calendar")
    put_note(
        0,
        0.03,
        0.76,
        0.22,
        0.095,
        "NAS 固件维护",
        "本周六 22:00 停机升级\n· 备份配置\n· 校验媒体库",
        0,
        13,
        1,
    )

    # ---- 第 2 页 ----
    for x, y, name, url, color in PAGE1_ICONS:
        put_block(1, x, y, 1, 1, item_json=item(name, url, color))

    put_block(1, 8, 0, 2, 1, widget_type="weather", config={"city": "杭州"})
    put_note(
        1,
        0.10,
        0.62,
        0.24,
        0.18,
        "周末待办",
        "· 备份 NAS 相册\n· 整理书架",
        2,
        15,
        2,
    )


def _next_ord(conn: sqlite3.Connection, scope_key: str, table: str = "blocks") -> int:
    if table not in {"blocks", "notes"}:
        raise ValueError(f"未知表 {table}")
    row = conn.execute(
        f"SELECT COALESCE(MAX(ord), 0) + 1 AS next FROM {table} WHERE scope_key = ?",
        (scope_key,),
    ).fetchone()
    return int(row["next"])
