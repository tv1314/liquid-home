"""HTTP 层：路由、鉴权、错误格式、静态文件。

启动：`cd server && python run.py`（或 `uvicorn app.main:app`）。
"""

from __future__ import annotations

import logging
import uuid
from pathlib import Path
from typing import Literal

from fastapi import Depends, FastAPI, File, Form, Query, Request, Response, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException as StarletteHTTPException

from .config import Config, load_config
from .db import Database
from .errors import STATUS_CODES, ApiError
from .favicon import FaviconError, InvalidIconUrl, fetch_favicon
from .images import image_size, sniff_mime
from .schemas import (
    AccountUpdateIn,
    BlockIn,
    IconFetchIn,
    SearchHistoryIn,
    BlockPatch,
    DesktopSaveIn,
    LayoutSaveIn,
    LoginIn,
    MergeIn,
    NoteIn,
    NotePatch,
    Scope,
    SettingsIn,
)
from .store import SCOPE_PUBLIC, Store, user_scope
from .util import utc_now_iso

logger = logging.getLogger("liquid")

ALLOWED_UPLOAD_TYPES = {
    "image/png": ".png",
    "image/jpeg": ".jpg",
    "image/webp": ".webp",
}


def get_store(request: Request) -> Store:
    return request.app.state.store


def _bearer_token(request: Request) -> str:
    header = request.headers.get("authorization", "")
    scheme, _, token = header.partition(" ")
    token = token.strip()
    if not header or scheme.lower() != "bearer" or not token:
        raise ApiError.unauthorized("缺少 Authorization: Bearer <token>")
    return token


def optional_user(
    request: Request, store: Store = Depends(get_store)
) -> dict | None:
    header = request.headers.get("authorization", "").strip()
    if not header:
        return None
    return store.authenticate(_bearer_token(request))


def read_scope(scope: Scope, user: dict | None) -> str:
    if scope == "public":
        return SCOPE_PUBLIC
    if user is None:
        raise ApiError.unauthorized("查看用户桌面需要登录")
    return user_scope(int(user["id"]))


def write_scope(scope: Scope, user: dict | None) -> str:
    if scope == "public":
        if user is None or user.get("role") != "admin":
            raise ApiError.forbidden("公共桌面仅管理员可修改")
        return SCOPE_PUBLIC
    if user is None:
        raise ApiError.unauthorized("写入用户桌面需要登录")
    return user_scope(int(user["id"]))


def create_app(config: Config | None = None) -> FastAPI:
    cfg = config or load_config()
    store = Store(Database(cfg.db_path), cfg)
    store.init()

    app = FastAPI(
        title="Liquid Home API",
        version="1.0.0",
        description="Liquid Home 桌面的持久化后端（FastAPI + SQLite）",
    )
    app.state.store = store
    app.state.config = cfg

    app.add_middleware(
        CORSMiddleware,
        allow_origins=list(cfg.cors_origins),
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=["*"],
    )

    # ------------------------------------------------------------------
    # 错误格式
    # ------------------------------------------------------------------

    @app.exception_handler(ApiError)
    async def _api_error(_: Request, exc: ApiError) -> JSONResponse:
        return JSONResponse(
            {"error": {"code": exc.code, "message": exc.message}},
            status_code=exc.status_code,
        )

    @app.exception_handler(RequestValidationError)
    async def _validation_error(_: Request, exc: RequestValidationError) -> JSONResponse:
        errors = exc.errors()
        message = "参数不合法"
        if errors:
            first = errors[0]
            parts = [str(part) for part in first.get("loc", ()) if part not in ("body",)]
            where = ".".join(parts) or "body"
            message = f"{where}: {first.get('msg', '参数不合法')}"
        return JSONResponse(
            {"error": {"code": "invalid_argument", "message": message}},
            status_code=400,
        )

    @app.exception_handler(StarletteHTTPException)
    async def _http_error(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        code = STATUS_CODES.get(exc.status_code, "error")
        detail = exc.detail if isinstance(exc.detail, str) else str(exc.detail)
        return JSONResponse(
            {"error": {"code": code, "message": detail}},
            status_code=exc.status_code,
        )

    @app.exception_handler(Exception)
    async def _unhandled(_: Request, exc: Exception) -> JSONResponse:
        logger.exception("未处理异常", exc_info=exc)
        return JSONResponse(
            {"error": {"code": "internal", "message": "服务端内部错误"}},
            status_code=500,
        )

    # ------------------------------------------------------------------
    # 基础
    # ------------------------------------------------------------------

    @app.get("/api/health")
    def health() -> dict:
        return {"status": "ok", "time": utc_now_iso()}

    # ------------------------------------------------------------------
    # 认证
    # ------------------------------------------------------------------

    @app.post("/api/auth/login")
    def login(body: LoginIn) -> dict:
        return store.login(body.username, body.password)

    @app.get("/api/auth/me")
    def me(user: dict | None = Depends(optional_user)) -> dict:
        if user is None:
            raise ApiError.unauthorized("需要登录")
        return user

    @app.put("/api/auth/account")
    def update_account(request: Request, body: AccountUpdateIn) -> dict:
        return store.update_account(_bearer_token(request), body)

    @app.get("/api/search-history")
    def list_search_history(
        request: Request,
        limit: int = 10,
        user: dict | None = Depends(optional_user),
    ) -> dict:
        if user is None:
            raise ApiError.unauthorized("登录后才能查看搜索记录")
        return {
            "items": store.list_search_history(
                int(user["id"]), max(1, min(limit, 50))
            )
        }

    @app.post("/api/search-history", status_code=201)
    def add_search_history(
        request: Request,
        body: SearchHistoryIn,
        user: dict | None = Depends(optional_user),
    ) -> dict:
        if user is None:
            raise ApiError.unauthorized("登录后才能保存搜索记录")
        return store.add_search_history(int(user["id"]), body.query)

    @app.delete("/api/search-history", status_code=204)
    def delete_search_history(
        request: Request,
        query: str | None = None,
        user: dict | None = Depends(optional_user),
    ) -> None:
        if user is None:
            raise ApiError.unauthorized("登录后才能清理搜索记录")
        store.delete_search_history(int(user["id"]), query)

    @app.post("/api/icons")
    def fetch_icon(
        request: Request,
        body: IconFetchIn,
        user: dict | None = Depends(optional_user),
    ) -> dict:
        if user is None:
            raise ApiError.unauthorized("获取网站图标需要登录")
        try:
            result = fetch_favicon(cfg.upload_dir, body.url)
        except InvalidIconUrl as exc:
            raise ApiError.bad_request(str(exc)) from exc
        except FaviconError as exc:
            raise ApiError.not_found(str(exc)) from exc
        # 只存相对地址，避免反代/改端口后数据库里留下旧域名。
        return {
            "url": f"/media/{result.rel_path}" if result.rel_path else None,
            "width": result.width,
            "height": result.height,
            "cached": result.cached,
            "low_resolution": result.low_resolution,
            "reason": result.reason,
        }

    @app.post("/api/auth/logout", status_code=204)
    def logout(request: Request) -> Response:
        store.logout(_bearer_token(request))
        return Response(status_code=204)

    # ------------------------------------------------------------------
    # 设置
    # ------------------------------------------------------------------

    @app.get("/api/settings")
    def get_settings(
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        key = read_scope(scope, user)
        nickname = None
        if key != SCOPE_PUBLIC and user is not None:
            nickname = user.get("nickname")
        return store.get_settings(key, nickname)

    @app.put("/api/settings")
    def put_settings(
        body: SettingsIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        key = write_scope(scope, user)
        return store.put_settings(key, body)

    # ------------------------------------------------------------------
    # 桌面 / 布局
    # ------------------------------------------------------------------

    @app.get("/api/desktop")
    def get_desktop(
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.get_desktop(read_scope(scope, user))

    @app.put("/api/desktop")
    def replace_desktop(
        body: DesktopSaveIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.replace_desktop(write_scope(scope, user), body)

    @app.put("/api/desktop/layout")
    def save_layout(
        body: LayoutSaveIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        updated = store.save_layout(write_scope(scope, user), body)
        return {"updated": updated}

    # ------------------------------------------------------------------
    # 块
    # ------------------------------------------------------------------

    @app.post("/api/blocks", status_code=201)
    def create_block(
        body: BlockIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.create_block(write_scope(scope, user), body)

    @app.put("/api/blocks/{block_id}")
    def update_block(
        block_id: str,
        body: BlockPatch,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.update_block(write_scope(scope, user), block_id, body)

    @app.delete("/api/blocks/{block_id}", status_code=204)
    def delete_block(
        block_id: str,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> Response:
        store.delete_block(write_scope(scope, user), block_id)
        return Response(status_code=204)

    @app.post("/api/blocks/{block_id}/merge")
    def merge_blocks(
        block_id: str,
        body: MergeIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        key = write_scope(scope, user)
        return {
            "block": store.merge_blocks(key, block_id, body.member_ids, body.name)
        }

    @app.post("/api/blocks/{block_id}/split")
    def split_block(
        block_id: str,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return {"blocks": store.split_block(write_scope(scope, user), block_id)}

    # ------------------------------------------------------------------
    # 页
    # ------------------------------------------------------------------

    @app.post("/api/pages", status_code=201)
    def add_page(
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.add_page(write_scope(scope, user))

    @app.delete("/api/pages/{index}", status_code=204)
    def delete_page(
        index: int,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> Response:
        store.delete_page(write_scope(scope, user), index)
        return Response(status_code=204)

    # ------------------------------------------------------------------
    # 便签
    # ------------------------------------------------------------------

    @app.post("/api/notes", status_code=201)
    def create_note(
        body: NoteIn,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.create_note(write_scope(scope, user), body)

    @app.put("/api/notes/{note_id}")
    def update_note(
        note_id: str,
        body: NotePatch,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        return store.update_note(write_scope(scope, user), note_id, body)

    @app.delete("/api/notes/{note_id}", status_code=204)
    def delete_note(
        note_id: str,
        scope: Scope = Query("user"),
        user: dict | None = Depends(optional_user),
    ) -> Response:
        store.delete_note(write_scope(scope, user), note_id)
        return Response(status_code=204)

    # ------------------------------------------------------------------
    # 上传
    # ------------------------------------------------------------------

    @app.post("/api/uploads", status_code=201)
    async def upload(
        request: Request,
        file: UploadFile = File(...),
        purpose: Literal["avatar", "wallpaper"] = Form(...),
        scope: Scope = Form("user"),
        user: dict | None = Depends(optional_user),
    ) -> dict:
        if user is None:
            raise ApiError.unauthorized("上传需要登录")
        if scope == "public" and user.get("role") != "admin":
            raise ApiError.forbidden("公共桌面的上传仅管理员可用")

        limit = (
            cfg.max_avatar_bytes if purpose == "avatar" else cfg.max_wallpaper_bytes
        )
        data = await file.read(limit + 1)
        if not data:
            raise ApiError.bad_request("上传文件为空")
        if len(data) > limit:
            raise ApiError.too_large(
                f"{'头像' if purpose == 'avatar' else '壁纸'}不能超过 "
                f"{limit // (1024 * 1024)}MB"
            )
        mime = sniff_mime(data)
        if mime not in ALLOWED_UPLOAD_TYPES:
            raise ApiError(
                415,
                "unsupported_media_type",
                "仅支持 png / jpeg / webp 图片",
            )

        suffix = ALLOWED_UPLOAD_TYPES[mime]
        rel_path = f"{purpose}/{int(user['id'])}/{uuid.uuid4().hex}{suffix}"
        target = cfg.upload_dir / rel_path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

        size = image_size(data)
        width, height = size if size else (None, None)
        store.record_upload(
            user_id=int(user["id"]),
            scope=scope,
            purpose=purpose,
            rel_path=rel_path,
            mime=mime,
            size=len(data),
            width=width,
            height=height,
        )
        # 同上：上传记录只给前端相对路径。
        return {
            "url": f"/media/{rel_path}",
            "width": width,
            "height": height,
        }

    # ------------------------------------------------------------------
    # 静态文件
    # ------------------------------------------------------------------

    cfg.upload_dir.mkdir(parents=True, exist_ok=True)
    app.mount(
        "/media",
        StaticFiles(directory=str(cfg.upload_dir)),
        name="media",
    )

    web_root = Path(cfg.web_root) if cfg.web_root else None
    if web_root is not None and web_root.is_dir():
        app.mount("/", StaticFiles(directory=str(web_root), html=True), name="web")

    return app
