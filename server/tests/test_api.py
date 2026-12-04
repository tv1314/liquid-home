"""后端接口自测：覆盖鉴权、权限、设置、布局、块、页、便签、上传、重启持久化。"""

from __future__ import annotations

from pathlib import Path
from urllib.parse import urlparse

import json

import pytest
from fastapi.testclient import TestClient

from app.config import Config
from app.main import create_app

# 只需 IHDR 就能读到 1×1（后端只做体积与尺寸校验，不做解码）。
PNG_1PX = (
    b"\x89PNG\r\n\x1a\n"
    b"\x00\x00\x00\rIHDR"
    b"\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00"
    b"\x1f\x15\xc4\x89"
)

SETTINGS_KEYS = {
    "light_mode",
    "show_date_pill",
    "wallpaper_index",
    "custom_wallpaper_url",
    "wallpaper_fit",
    "wallpaper_blur",
    "nickname",
    "avatar_index",
    "avatar_image",
    "search_engine",
}


def make_config(tmp_path: Path) -> Config:
    return Config(
        db_path=tmp_path / "liquid.db",
        upload_dir=tmp_path / "uploads",
        secret="test-secret",
        token_ttl_seconds=3600,
        admin_username="admin",
        admin_password="admin123",
        admin_nickname="管理员",
        cors_origins=("*",),
        web_root=None,
        seed_demo=True,
    )


@pytest.fixture()
def client(tmp_path: Path):
    app = create_app(make_config(tmp_path))
    with TestClient(app) as test_client:
        yield test_client


def login(client: TestClient, username: str = "admin", password: str = "admin123") -> str:
    response = client.post(
        "/api/auth/login", json={"username": username, "password": password}
    )
    assert response.status_code == 200, response.text
    return response.json()["token"]


def auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def error_of(response) -> dict:
    body = response.json()
    assert set(body) == {"error"}, body
    assert "code" in body["error"] and "message" in body["error"]
    return body["error"]


# ---------------------------------------------------------------------------
# 基础 / 认证
# ---------------------------------------------------------------------------


def test_health(client: TestClient) -> None:
    response = client.get("/api/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_login_me_logout(client: TestClient) -> None:
    bad = client.post(
        "/api/auth/login", json={"username": "admin", "password": "wrong"}
    )
    assert bad.status_code == 401
    assert error_of(bad)["code"] == "invalid_credentials"

    token = login(client)
    assert token.startswith("eyJ")

    me = client.get("/api/auth/me", headers=auth(token))
    assert me.status_code == 200
    assert me.json() == {
        "id": 1,
        "username": "admin",
        "nickname": "管理员",
        "avatar_url": None,
        "role": "admin",
    }

    assert client.post("/api/auth/logout", headers=auth(token)).status_code == 204
    assert client.get("/api/auth/me", headers=auth(token)).status_code == 401
    # 未带 token
    assert client.get("/api/auth/me").status_code == 401


def test_invalid_token_is_401(client: TestClient) -> None:
    response = client.get("/api/settings?scope=public", headers=auth("not-a-jwt"))
    assert response.status_code == 401
    assert error_of(response)["code"] == "unauthorized"


def test_unknown_route_uses_error_shape(client: TestClient) -> None:
    response = client.get("/api/does-not-exist")
    assert response.status_code == 404
    assert error_of(response)["code"] == "not_found"


# ---------------------------------------------------------------------------
# 作用域与权限
# ---------------------------------------------------------------------------


def test_public_is_read_only_for_guests(client: TestClient) -> None:
    settings = client.get("/api/settings?scope=public")
    assert settings.status_code == 200
    body = settings.json()
    assert SETTINGS_KEYS <= set(body)
    assert body["search_engine"] == "bing"
    assert body["updated_at"].endswith("Z")

    desktop = client.get("/api/desktop?scope=public")
    assert desktop.status_code == 200
    payload = desktop.json()
    assert payload["scope"] == "public"
    assert payload["columns"] == 12
    assert [page["index"] for page in payload["pages"]] == [0, 1]
    assert len(payload["blocks"]) >= 40
    assert any(block["kind"] == "widget" for block in payload["blocks"])
    assert any(
        block.get("item", {}).get("kind") == "folder"
        for block in payload["blocks"]
        if block["kind"] == "icon"
    )
    assert len(payload["notes"]) == 2

    assert client.put("/api/settings?scope=public", json={}).status_code == 403
    assert client.post("/api/pages?scope=public").status_code == 403

    # 用户作用域需要登录
    assert client.get("/api/desktop?scope=user").status_code == 401
    assert client.get("/api/settings?scope=user").status_code == 401


def test_normal_user_cannot_write_public(client: TestClient) -> None:
    client.app.state.store.create_user("alice", "alicepw", nickname="Alice")
    token = login(client, "alice", "alicepw")

    assert (
        client.put("/api/settings?scope=public", json={}, headers=auth(token)).status_code
        == 403
    )
    assert (
        client.post(
            "/api/blocks?scope=public",
            headers=auth(token),
            json={"kind": "widget", "page": 0, "x": 0, "y": 0, "w": 1, "h": 1,
                  "widget_type": "clock"},
        ).status_code
        == 403
    )
    # 自己的 user 作用域可写，且与 public 隔离
    own = client.put(
        "/api/settings?scope=user",
        headers=auth(token),
        json={"light_mode": True, "nickname": "Alice"},
    )
    assert own.status_code == 200
    assert own.json()["light_mode"] is True
    assert client.get("/api/settings?scope=public").json()["light_mode"] is False


def test_update_account(client: TestClient) -> None:
    token = login(client)  # admin / admin123
    other = login(client)  # 第二个会话，改密后应失效

    wrong = client.put(
        "/api/auth/account",
        headers=auth(token),
        json={"current_password": "nope", "password": "654321"},
    )
    assert wrong.status_code == 400
    assert error_of(wrong)["code"] == "invalid_credentials"

    changed = client.put(
        "/api/auth/account",
        headers=auth(token),
        json={
            "username": "boss",
            "password": "654321",
            "current_password": "admin123",
        },
    )
    assert changed.status_code == 200, changed.text
    assert changed.json()["username"] == "boss"

    # 当前会话保留，其它会话被踢下线
    assert client.get("/api/auth/me", headers=auth(token)).status_code == 200
    assert client.get("/api/auth/me", headers=auth(other)).status_code == 401

    # 旧账号密码失效，新账号可登录
    old = client.post(
        "/api/auth/login", json={"username": "admin", "password": "admin123"}
    )
    assert old.status_code == 401
    fresh = client.post(
        "/api/auth/login", json={"username": "boss", "password": "654321"}
    )
    assert fresh.status_code == 200
    assert fresh.json()["user"]["username"] == "boss"


def test_update_account_rejects_taken_username(client: TestClient) -> None:
    token = login(client)
    client.app.state.store.create_user("alice", "alicepw")
    conflict = client.put(
        "/api/auth/account",
        headers=auth(token),
        json={"username": "alice", "current_password": "admin123"},
    )
    assert conflict.status_code == 409
    assert error_of(conflict)["code"] == "conflict"

    short = client.put(
        "/api/auth/account",
        headers=auth(token),
        json={"password": "123", "current_password": "admin123"},
    )
    assert short.status_code == 400


# ---------------------------------------------------------------------------
# 设置
# ---------------------------------------------------------------------------


def test_settings_roundtrip(client: TestClient) -> None:
    token = login(client)
    current = client.get("/api/settings?scope=user", headers=auth(token)).json()
    assert current["nickname"] == "管理员"

    updated = client.put(
        "/api/settings?scope=user",
        headers=auth(token),
        json={
            "light_mode": True,
            "show_date_pill": False,
            "show_search": False,
            "wallpaper_index": 3,
            "custom_wallpaper_url": "/media/wallpaper/1/a.png",
            "wallpaper_fit": "tile",
            "wallpaper_blur": 12.5,
            "nickname": "tv1314",
            "avatar_index": 4,
            "avatar_image": None,
            "search_engine": "baidu",
        },
    )
    assert updated.status_code == 200, updated.text
    body = updated.json()
    assert body["light_mode"] is True
    assert body["show_search"] is False
    assert body["wallpaper_fit"] == "tile"
    assert body["wallpaper_blur"] == 12.5
    assert body["search_engine"] == "baidu"

    again = client.get("/api/settings?scope=user", headers=auth(token)).json()
    assert again == body

    invalid = client.put(
        "/api/settings?scope=user",
        headers=auth(token),
        json={"wallpaper_index": 9},
    )
    assert invalid.status_code == 400
    assert error_of(invalid)["code"] == "invalid_argument"


# ---------------------------------------------------------------------------
# 桌面布局
# ---------------------------------------------------------------------------


def test_layout_batch_save(client: TestClient) -> None:
    token = login(client)
    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    blocks = [block for block in desktop["blocks"] if block["page"] == 0][:2]
    assert len(blocks) == 2

    payload = {
        "columns": 16,
        "blocks": [
            {"id": blocks[0]["id"], "page": 0, "x": 5, "y": 1, "w": 1, "h": 1},
            {"id": blocks[1]["id"], "page": 0, "x": 9, "y": 3, "w": 2, "h": 1},
        ],
    }
    response = client.put(
        "/api/desktop/layout?scope=user", headers=auth(token), json=payload
    )
    assert response.status_code == 200, response.text
    assert response.json() == {"updated": 2}

    refreshed = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert refreshed["columns"] == 16
    by_id = {block["id"]: block for block in refreshed["blocks"]}
    first = by_id[blocks[0]["id"]]
    assert (first["x"], first["y"]) == (5, 1)
    assert first["layouts"]["16"] == [5, 1, 1, 1]
    second = by_id[blocks[1]["id"]]
    assert (second["x"], second["y"], second["w"], second["h"]) == (9, 3, 2, 1)

    missing = client.put(
        "/api/desktop/layout?scope=user",
        headers=auth(token),
        json={"columns": 12, "blocks": [
            {"id": "no-such-block", "page": 0, "x": 0, "y": 0, "w": 1, "h": 1}
        ]},
    )
    assert missing.status_code == 404


# ---------------------------------------------------------------------------
# 块
# ---------------------------------------------------------------------------


def test_block_crud(client: TestClient) -> None:
    token = login(client)
    created = client.post(
        "/api/blocks?scope=user",
        headers=auth(token),
        json={
            "kind": "icon",
            "page": 0,
            "x": 3,
            "y": 4,
            "w": 1,
            "h": 1,
            "item": {
                "name": "测试站",
                "url": "https://example.com",
                "kind": "link",
                "icon_mode": "favicon",
                "icon_url": "https://example.com/favicon.ico",
                "color": 4284438527,
                "open_mode": "newTab",
            },
        },
    )
    assert created.status_code == 201, created.text
    block = created.json()
    assert block["id"].startswith("icon-")
    assert block["item"]["name"] == "测试站"
    assert block["item"]["id"].startswith("item-")
    assert block["item"]["color"] == 4284438527
    assert block["layouts"] == {}

    duplicate = client.post(
        "/api/blocks?scope=user",
        headers=auth(token),
        json={
            "id": block["id"],
            "kind": "widget",
            "widget_type": "clock",
            "page": 0,
            "x": 0,
            "y": 0,
            "w": 2,
            "h": 1,
        },
    )
    assert duplicate.status_code == 409

    patched = client.put(
        f"/api/blocks/{block['id']}?scope=user",
        headers=auth(token),
        json={"x": 6, "y": 2, "w": 1, "h": 1, "item": {"name": "改名后的站"}},
    )
    assert patched.status_code == 200, patched.text
    assert patched.json()["item"]["name"] == "改名后的站"
    assert (patched.json()["x"], patched.json()["y"]) == (6, 2)

    listed = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert any(item["id"] == block["id"] for item in listed["blocks"])

    assert (
        client.delete(f"/api/blocks/{block['id']}?scope=user", headers=auth(token)).status_code
        == 204
    )
    assert (
        client.delete(f"/api/blocks/{block['id']}?scope=user", headers=auth(token)).status_code
        == 404
    )


def test_block_requires_item_or_widget_type(client: TestClient) -> None:
    token = login(client)
    bad_icon = client.post(
        "/api/blocks?scope=user",
        headers=auth(token),
        json={"kind": "icon", "page": 0, "x": 0, "y": 0, "w": 1, "h": 1},
    )
    assert bad_icon.status_code == 400
    bad_widget = client.post(
        "/api/blocks?scope=user",
        headers=auth(token),
        json={"kind": "widget", "page": 0, "x": 0, "y": 0, "w": 1, "h": 1},
    )
    assert bad_widget.status_code == 400


def test_merge_and_split(client: TestClient) -> None:
    token = login(client)

    def new_icon(name: str, x: int) -> dict:
        response = client.post(
            "/api/blocks?scope=user",
            headers=auth(token),
            json={
                "kind": "icon",
                "page": 0,
                "x": x,
                "y": 8,
                "w": 1,
                "h": 1,
                "item": {"name": name, "url": "https://example.com", "color": 4278255360},
            },
        )
        assert response.status_code == 201, response.text
        return response.json()

    target = new_icon("A", 0)
    member = new_icon("B", 1)

    merged = client.post(
        f"/api/blocks/{target['id']}/merge?scope=user",
        headers=auth(token),
        json={"member_ids": [member["id"]], "name": "合并夹"},
    )
    assert merged.status_code == 200, merged.text
    folder = merged.json()["block"]
    assert folder["item"]["kind"] == "folder"
    assert folder["item"]["name"] == "合并夹"
    assert [child["name"] for child in folder["item"]["children"]] == ["A", "B"]

    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    ids = {block["id"] for block in desktop["blocks"]}
    assert target["id"] in ids and member["id"] not in ids

    # 文件夹不能嵌套
    extra = new_icon("C", 2)
    nested = client.post(
        f"/api/blocks/{folder['id']}/merge?scope=user",
        headers=auth(token),
        json={"member_ids": [extra["id"]]},
    )
    assert nested.status_code == 200
    assert len(nested.json()["block"]["item"]["children"]) == 3

    folder_with_child = new_icon("D", 3)
    nested_again = client.post(
        f"/api/blocks/{folder_with_child['id']}/merge?scope=user",
        headers=auth(token),
        json={"member_ids": [folder["id"]]},
    )
    assert nested_again.status_code == 400

    split = client.post(
        f"/api/blocks/{folder['id']}/split?scope=user", headers=auth(token)
    )
    assert split.status_code == 200, split.text
    created = split.json()["blocks"]
    assert len(created) == 3
    assert all(block["kind"] == "icon" for block in created)
    assert all(block["page"] == 0 for block in created)

    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert folder["id"] not in {block["id"] for block in desktop["blocks"]}
    # 新块的坐标互不重叠
    cells = {(block["x"], block["y"]) for block in created}
    assert len(cells) == len(created)


# ---------------------------------------------------------------------------
# 页
# ---------------------------------------------------------------------------


def test_pages_add_delete_and_renumber(client: TestClient) -> None:
    token = login(client)
    added = client.post("/api/pages?scope=user", headers=auth(token))
    assert added.status_code == 201
    assert added.json() == {"index": 2}

    # 有内容的页不允许删除
    busy = client.delete("/api/pages/0?scope=user", headers=auth(token))
    assert busy.status_code == 409
    assert error_of(busy)["code"] == "conflict"

    # 新加的空页可以删除
    assert (
        client.delete("/api/pages/2?scope=user", headers=auth(token)).status_code == 204
    )
    assert [
        page["index"]
        for page in client.get("/api/desktop?scope=user", headers=auth(token)).json()[
            "pages"
        ]
    ] == [0, 1]

    # 清空第 0 页后删除，剩余页要重新编号
    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    for note in [item for item in desktop["notes"] if item["page"] == 0]:
        assert (
            client.delete(
                f"/api/notes/{note['id']}?scope=user", headers=auth(token)
            ).status_code
            == 204
        )
    for block in [item for item in desktop["blocks"] if item["page"] == 0]:
        assert (
            client.delete(
                f"/api/blocks/{block['id']}?scope=user", headers=auth(token)
            ).status_code
            == 204
        )
    page_one_block = next(
        item
        for item in desktop["blocks"]
        if item["page"] == 1
    )
    assert (
        client.delete("/api/pages/0?scope=user", headers=auth(token)).status_code == 204
    )
    after = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert [page["index"] for page in after["pages"]] == [0]
    assert {item["id"]: item["page"] for item in after["blocks"]}[
        page_one_block["id"]
    ] == 0

    # 只剩一页时拒绝再删
    last = client.delete("/api/pages/0?scope=user", headers=auth(token))
    assert last.status_code == 409


def test_desktop_revision_prevents_stale_overwrite(client: TestClient) -> None:
    token = login(client)
    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    revision = desktop["revision"]
    payload = {
        "columns": desktop["columns"],
        "pages": desktop["pages"],
        "blocks": desktop["blocks"],
        "notes": desktop["notes"],
        "base_revision": revision,
    }

    first = client.put("/api/desktop?scope=user", headers=auth(token), json=payload)
    assert first.status_code == 200, first.text
    assert first.json()["revision"] == revision + 1

    # 另一个窗口拿着旧 revision 提交 → 409，不会覆盖新布局
    stale = client.put("/api/desktop?scope=user", headers=auth(token), json=payload)
    assert stale.status_code == 409
    assert error_of(stale)["code"] == "conflict"
    assert (
        client.get("/api/desktop?scope=user", headers=auth(token)).json()["revision"]
        == revision + 1
    )

    # 不带 base_revision 的旧客户端仍可写入（兼容）
    payload.pop("base_revision")
    assert (
        client.put("/api/desktop?scope=user", headers=auth(token), json=payload).status_code
        == 200
    )


# ---------------------------------------------------------------------------
# 便签
# ---------------------------------------------------------------------------


def test_note_crud(client: TestClient) -> None:
    token = login(client)
    created = client.post(
        "/api/notes?scope=user",
        headers=auth(token),
        json={
            "page": 0,
            "x": 0.1,
            "y": 0.2,
            "w": 0.2,
            "h": 0.1,
            "title": "待办",
            "text": "写测试",
            "color_index": 5,
            "font_size": 14,
            "locked": False,
        },
    )
    assert created.status_code == 201, created.text
    note = created.json()
    assert note["id"].startswith("note-")
    assert note["z"] >= 1
    assert note["color_index"] == 5

    patched = client.put(
        f"/api/notes/{note['id']}?scope=user",
        headers=auth(token),
        json={"title": "改过的标题", "x": 0.3, "locked": True},
    )
    assert patched.status_code == 200
    assert patched.json()["title"] == "改过的标题"
    assert patched.json()["x"] == 0.3
    assert patched.json()["locked"] is True

    listed = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert any(item["id"] == note["id"] for item in listed["notes"])

    assert (
        client.delete(f"/api/notes/{note['id']}?scope=user", headers=auth(token)).status_code
        == 204
    )
    assert (
        client.delete(f"/api/notes/{note['id']}?scope=user", headers=auth(token)).status_code
        == 404
    )


def test_note_layouts_roundtrip(client: TestClient) -> None:
    token = login(client)
    created = client.post(
        "/api/notes?scope=user",
        headers=auth(token),
        json={
            "page": 0,
            "x": 0.1,
            "y": 0.2,
            "w": 0.3,
            "h": 0.1,
            "layouts": {
                "12": [0.1, 0.2, 0.3, 0.1],
                "4": [0.4, 0.5, 0.6, 0.2],
            },
        },
    )
    assert created.status_code == 201, created.text
    note = created.json()
    assert note["layouts"]["12"] == [0.1, 0.2, 0.3, 0.1]
    assert note["layouts"]["4"] == [0.4, 0.5, 0.6, 0.2]

    patched = client.put(
        f"/api/notes/{note['id']}?scope=user",
        headers=auth(token),
        json={"layouts": {"16": [0.2, 0.2, 0.4, 0.3]}},
    )
    assert patched.status_code == 200
    assert patched.json()["layouts"] == {"16": [0.2, 0.2, 0.4, 0.3]}

    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    saved = next(item for item in desktop["notes"] if item["id"] == note["id"])
    assert saved["layouts"] == {"16": [0.2, 0.2, 0.4, 0.3]}


# ---------------------------------------------------------------------------
# 上传
# ---------------------------------------------------------------------------


def test_upload_avatar(client: TestClient) -> None:
    token = login(client)
    response = client.post(
        "/api/uploads",
        headers=auth(token),
        data={"purpose": "avatar"},
        files={"file": ("a.png", PNG_1PX, "image/png")},
    )
    assert response.status_code == 201, response.text
    body = response.json()
    assert body["width"] == 1 and body["height"] == 1
    assert body["url"].startswith("/media/avatar/1/")
    assert "/media/avatar/1/" in body["url"]

    served = client.get(urlparse(body["url"]).path)
    assert served.status_code == 200
    assert served.content == PNG_1PX


def test_upload_rejects_bad_type_and_oversize(client: TestClient) -> None:
    token = login(client)
    bad = client.post(
        "/api/uploads",
        headers=auth(token),
        data={"purpose": "avatar"},
        files={"file": ("a.txt", b"hello", "text/plain")},
    )
    assert bad.status_code == 415
    assert error_of(bad)["code"] == "unsupported_media_type"

    big = client.post(
        "/api/uploads",
        headers=auth(token),
        data={"purpose": "avatar"},
        files={"file": ("big.png", PNG_1PX + b"\x00" * (2 * 1024 * 1024), "image/png")},
    )
    assert big.status_code == 413
    assert error_of(big)["code"] == "payload_too_large"

    anonymous = client.post(
        "/api/uploads",
        data={"purpose": "avatar"},
        files={"file": ("a.png", PNG_1PX, "image/png")},
    )
    assert anonymous.status_code == 401


# ---------------------------------------------------------------------------
# 重启后仍在（SQLite 落地）
# ---------------------------------------------------------------------------


def test_data_survives_restart(tmp_path: Path) -> None:
    config = make_config(tmp_path)
    app = create_app(config)
    with TestClient(app) as first:
        token = login(first)
        client_changed = first.put(
            "/api/settings?scope=user",
            headers=auth(token),
            json={"search_engine": "google", "nickname": "持久化"},
        )
        assert client_changed.status_code == 200
        block = first.post(
            "/api/blocks?scope=user",
            headers=auth(token),
            json={
                "kind": "icon",
                "page": 0,
                "x": 2,
                "y": 9,
                "w": 1,
                "h": 1,
                "item": {"name": "重启后还在"},
            },
        ).json()
        note = first.post(
            "/api/notes?scope=user",
            headers=auth(token),
            json={"page": 0, "x": 0.5, "y": 0.5, "w": 0.2, "h": 0.1, "title": "便签"},
        ).json()

    # 同一份数据库、新的进程内实例
    reopened = create_app(config)
    with TestClient(reopened) as second:
        # 旧 token 仍然有效（secret 落在数据库里）
        settings = second.get("/api/settings?scope=user", headers=auth(token))
        assert settings.status_code == 200
        assert settings.json()["search_engine"] == "google"
        assert settings.json()["nickname"] == "持久化"

        desktop = second.get("/api/desktop?scope=user", headers=auth(token)).json()
        assert any(item["id"] == block["id"] for item in desktop["blocks"])
        assert any(item["id"] == note["id"] for item in desktop["notes"])


# ---------------------------------------------------------------------------
# 整份桌面覆盖保存（前端联调入口）
# ---------------------------------------------------------------------------


def test_desktop_replace(client: TestClient) -> None:
    token = login(client)
    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    payload = {
        "columns": 16,
        "pages": desktop["pages"],
        "blocks": desktop["blocks"],
        "notes": desktop["notes"],
    }
    payload["blocks"][0]["x"] = 11
    payload["blocks"][0]["y"] = 5
    payload["notes"][0]["title"] = "整份保存"
    removed = payload["blocks"].pop()["id"]

    response = client.put(
        "/api/desktop?scope=user", headers=auth(token), json=payload
    )
    assert response.status_code == 200, response.text
    saved = response.json()
    assert saved["columns"] == 16
    assert saved["blocks"][0]["id"] == payload["blocks"][0]["id"]
    assert (saved["blocks"][0]["x"], saved["blocks"][0]["y"]) == (11, 5)
    assert removed not in {block["id"] for block in saved["blocks"]}
    assert saved["notes"][0]["title"] == "整份保存"

    again = client.get("/api/desktop?scope=user", headers=auth(token)).json()
    assert again["blocks"] == saved["blocks"]
    assert again["notes"] == saved["notes"]
    assert again["pages"] == saved["pages"]

    # 超出已有页数的块会自动补页
    extended = dict(payload)
    extended["pages"] = desktop["pages"]
    extra = dict(payload["blocks"][0])
    extra["id"] = "icon-extra"
    extra["page"] = 3
    extended["blocks"] = [extra]
    grown = client.put(
        "/api/desktop?scope=user", headers=auth(token), json=extended
    )
    assert grown.status_code == 200, grown.text
    assert [page["index"] for page in grown.json()["pages"]] == [0, 1, 2, 3]


def test_desktop_replace_validation_and_permissions(client: TestClient) -> None:
    token = login(client)
    desktop = client.get("/api/desktop?scope=user", headers=auth(token)).json()

    duplicate = {
        "columns": 12,
        "pages": [{"index": 0}],
        "blocks": [desktop["blocks"][0], desktop["blocks"][0]],
        "notes": [],
    }
    bad = client.put("/api/desktop?scope=user", headers=auth(token), json=duplicate)
    assert bad.status_code == 400
    assert error_of(bad)["code"] == "invalid_argument"

    missing_id = {
        "columns": 12,
        "pages": [{"index": 0}],
        "blocks": [{"kind": "widget", "widget_type": "clock", "page": 0,
                    "x": 0, "y": 0, "w": 1, "h": 1}],
        "notes": [],
    }
    bad = client.put("/api/desktop?scope=user", headers=auth(token), json=missing_id)
    assert bad.status_code == 400

    assert client.put("/api/desktop?scope=user", json={"columns": 12}).status_code == 401
    assert client.put("/api/desktop?scope=public", json={"columns": 12}).status_code == 403

    client.app.state.store.create_user("carol", "carolpw")
    carol = login(client, "carol", "carolpw")
    assert (
        client.put(
            "/api/desktop?scope=public", headers=auth(carol), json={"columns": 12}
        ).status_code
        == 403
    )


def _png_bytes(size: int) -> bytes:
    from io import BytesIO

    from PIL import Image

    buffer = BytesIO()
    Image.new("RGBA", (size, size), (40, 120, 255, 255)).save(buffer, "PNG")
    return buffer.getvalue()


def test_icon_fetch_prefers_high_resolution(client: TestClient, monkeypatch) -> None:
    html = (
        b'<html><head><link rel="apple-touch-icon" sizes="180x180" '
        b'href="/icon.png"></head></html>'
    )
    png = _png_bytes(180)
    calls: list[str] = []

    def fake_download(url: str) -> bytes:
        calls.append(url)
        return html if url.endswith("/") else png

    monkeypatch.setattr("app.favicon._download", fake_download)
    token = login(client)

    first = client.post(
        "/api/icons", headers=auth(token), json={"url": "https://example.com"}
    )
    assert first.status_code == 200, first.text
    body = first.json()
    assert body["cached"] is False
    assert body["low_resolution"] is False
    assert body["width"] == 180 and body["height"] == 180
    assert "/media/icons2/" in body["url"] and body["url"].endswith(".png")
    assert client.get(urlparse(body["url"]).path).status_code == 200

    downloaded = len(calls)
    second = client.post(
        "/api/icons", headers=auth(token), json={"url": "https://example.com/a"}
    )
    assert second.status_code == 200
    assert second.json()["cached"] is True
    assert len(calls) == downloaded

    bad = client.post(
        "/api/icons", headers=auth(token), json={"url": "file:///etc/passwd"}
    )
    assert bad.status_code == 400
    assert client.post("/api/icons", json={"url": "https://example.com"}).status_code == 401


def test_icon_low_resolution_falls_back(client: TestClient, monkeypatch) -> None:
    html = (
        b'<html><head><link rel="icon" sizes="16x16" href="/favicon.ico">'
        b"</head></html>"
    )
    png = _png_bytes(16)
    calls: list[str] = []

    def fake_download(url: str) -> bytes:
        calls.append(url)
        return html if url.endswith("/") else png

    monkeypatch.setattr("app.favicon._download", fake_download)
    token = login(client)

    first = client.post(
        "/api/icons", headers=auth(token), json={"url": "https://low.example"}
    )
    assert first.status_code == 200, first.text
    body = first.json()
    assert body["url"] is None
    assert body["low_resolution"] is True
    assert body["width"] == 16

    downloaded = len(calls)
    second = client.post(
        "/api/icons", headers=auth(token), json={"url": "https://low.example"}
    )
    assert second.status_code == 200
    assert second.json()["url"] is None
    assert second.json()["cached"] is True
    assert len(calls) == downloaded


def test_search_history_per_user(client: TestClient) -> None:
    token = login(client)
    assert client.get("/api/search-history").status_code == 401

    for query in ("Flutter", "NAS", "Flutter"):
        response = client.post(
            "/api/search-history",
            headers=auth(token),
            json={"query": query},
        )
        assert response.status_code == 201, response.text

    items = client.get("/api/search-history", headers=auth(token)).json()["items"]
    assert [item["query"] for item in items] == ["Flutter", "NAS"]
    assert items[0]["hits"] == 2

    assert (
        client.delete(
            "/api/search-history", headers=auth(token), params={"query": "NAS"}
        ).status_code
        == 204
    )
    items = client.get("/api/search-history", headers=auth(token)).json()["items"]
    assert [item["query"] for item in items] == ["Flutter"]

    assert (
        client.delete("/api/search-history", headers=auth(token)).status_code == 204
    )
    assert client.get("/api/search-history", headers=auth(token)).json()["items"] == []

    empty = client.post(
        "/api/search-history", headers=auth(token), json={"query": "   "}
    )
    assert empty.status_code == 400



def test_absolute_media_urls_migrated_to_relative(tmp_path: Path) -> None:
    from app.db import Database
    from app.store import Store

    config = make_config(tmp_path)
    db = Database(config.db_path)
    store = Store(db, config)
    store.init()

    with db.open() as conn:
        conn.execute(
            "INSERT OR REPLACE INTO settings(scope_key, data, updated_at) VALUES(?, ?, ?)",
            (
                "settings:test",
                json.dumps(
                    {
                        "avatar_image": "http://old.example:8123/media/avatar/1/a.png",
                        "custom_wallpaper_url": "/media/wallpaper/1/w.png",
                    }
                ),
                "2026-12-05T00:00:00Z",
            ),
        )
        block = conn.execute(
            "SELECT scope_key, id FROM blocks WHERE item IS NOT NULL LIMIT 1"
        ).fetchone()
        conn.execute(
            "UPDATE blocks SET item = ? WHERE scope_key = ? AND id = ?",
            (
                json.dumps(
                    {"icon_url": "https://old.example/media/icons2/a.png"}
                ),
                block["scope_key"],
                block["id"],
            ),
        )

    # 重启/再次初始化时完成存量迁移
    store.init()

    with db.open() as conn:
        settings = json.loads(
            conn.execute(
                "SELECT data FROM settings WHERE scope_key = 'settings:test'"
            ).fetchone()["data"]
        )
        assert settings["avatar_image"] == "/media/avatar/1/a.png"
        assert settings["custom_wallpaper_url"] == "/media/wallpaper/1/w.png"
        item = json.loads(
            conn.execute(
                "SELECT item FROM blocks WHERE scope_key = ? AND id = ?",
                (block["scope_key"], block["id"]),
            ).fetchone()["item"]
        )
        assert item["icon_url"] == "/media/icons2/a.png"
