# Liquid Home 后端

FastAPI + SQLite 实现，接口严格对齐 [`../docs/后端接口文档.md`](../docs/后端接口文档.md)。
前端（`lib/`）没有任何改动，后端可独立运行与验收。

## 快速开始

```bash
cd server
python -m venv .venv
.venv/Scripts/python -m pip install -r requirements.txt   # Windows
# source .venv/bin/activate && pip install -r requirements.txt  # macOS / Linux

.venv/Scripts/python run.py        # 监听 0.0.0.0:8000
```

首次启动会自动建表并写入：

- 管理员 `admin` / `123456`（可用 `LIQUID_ADMIN_USERNAME`、`LIQUID_ADMIN_PASSWORD` 覆盖）；
- 公共桌面（`scope=public`）与管理员自己的桌面，内容与前端 `_seed()` 演示数据一致（2 页、32 个图标 + 文件夹、4 张卡片、2 张便签）。

> 第一次部署后请立刻改密码：`python -m app.cli set-password admin <新密码>`。

自测：

```bash
cd server
.venv/Scripts/python -m pytest        # 18 个用例，覆盖鉴权/权限/CRUD/上传/整份桌面保存/重启持久化
```

## 目录

```
server/
  run.py              # 启动入口（uvicorn）
  app/
    main.py           # 路由、鉴权依赖、错误格式、静态文件
    store.py          # 持久化逻辑（设置/桌面/块/页/便签/上传）
    db.py             # SQLite 建表与连接
    schemas.py        # Pydantic 请求模型（字段名与 Dart toJson() 一致）
    seed.py           # 演示数据
    security.py       # PBKDF2 口令 + HS256 JWT（仅标准库）
    images.py         # 从文件头读 png/jpeg/webp 宽高
    cli.py            # 建用户 / 改密码 / 列用户
  data/               # 运行时生成：liquid.db + uploads/（已 gitignore）
  tests/test_api.py
```

## 环境变量

| 变量 | 默认值 | 说明 |
|---|---|---|
| `LIQUID_HOST` / `LIQUID_PORT` | `0.0.0.0` / `8000` | 监听地址 |
| `LIQUID_DB` | `server/data/liquid.db` | SQLite 文件 |
| `LIQUID_UPLOADS` | `server/data/uploads` | 上传目录 |
| `LIQUID_SECRET` | 自动生成并存库 | JWT 签名密钥；换掉会让所有 token 失效 |
| `LIQUID_TOKEN_TTL` | `2592000`（30 天） | token 有效期（秒） |
| `LIQUID_ADMIN_USERNAME` / `LIQUID_ADMIN_PASSWORD` / `LIQUID_ADMIN_NICKNAME` | `admin` / `123456` / `管理员` | 无管理员账号时的引导账号 |
| `LIQUID_CORS_ORIGINS` | `*` | 逗号分隔；Flutter Web 开发端口不同时要放开 |
| `LIQUID_WEB_ROOT` | `../build/web` | 存在时把 `flutter build web` 产物挂在 `/` |
| `LIQUID_SEED_DEMO` | `0` | 新桌面是否写入演示内容（默认空桌面） |

存储设计：每个作用域（`public`、`user:<id>`）在 `settings` / `desktops` / `pages` / `blocks` / `notes`
里按 `scope_key` 分区，互不影响；块的位置是真实坐标（`x/y/w/h`），`layouts` 用 JSON 保存各断点快照；
图标/文件夹整体以 JSON 存在 `blocks.item`（前端模型本身就是一棵树），其余字段仍落列。

## 已实现的接口

与接口文档一致：

- `POST /api/auth/login`、`GET /api/auth/me`、`POST /api/auth/logout`、`PUT /api/auth/account`
- `GET|PUT /api/settings?scope=user|public`
- `GET /api/desktop?scope=...`、`PUT /api/desktop/layout?scope=...`
- `POST /api/blocks`、`PUT|DELETE /api/blocks/{id}`、`POST /api/blocks/{id}/merge|split`
- `POST /api/pages`、`DELETE /api/pages/{index}`
- `POST /api/notes`、`PUT|DELETE /api/notes/{id}`
- `POST /api/uploads`（`multipart/form-data`：`file` + `purpose` + 可选 `scope`）
- `POST /api/icons`：按网址抓取 favicon，转 PNG 存到上传目录并返回本地 URL
- `GET/POST/DELETE /api/search-history`：按账号保存/读取/清理网页搜索记录

补充约定（文档未写死的响应形状）：

| 接口 | 响应 |
|---|---|
| `POST /api/blocks` | `201` + block 对象 |
| `POST /api/blocks/{id}/merge` | `200 {"block": {...}}`（文件夹块） |
| `POST /api/blocks/{id}/split` | `200 {"blocks": [...]}`（新生成的图标块，文件夹块已删除） |
| `POST /api/pages` | `201 {"index": n}` |
| 上传 | `201 {"url": "http://host:port/media/...", "width": ..., "height": ...}` |

另外提供一个**联调用**的整份覆盖接口（文档未列，属于扩展；其余接口保持不变）：

- `PUT /api/desktop?scope=user|public`，body 与 `GET /api/desktop` 的响应同构
  （`columns` / `pages` / `blocks` / `notes`），服务端在一个事务里整体替换该作用域，
  返回保存后的桌面。前端每次拖拽/改名/便签变更后防抖提交整份快照，避免逐条请求的时序问题。
  body 可带 `base_revision`（加载时的 `revision`）；不一致返回 `409`，避免另一个窗口用旧快照覆盖，
  客户端收到 409 会重新加载。不带时仍按“后写覆盖”兼容。

权限与错误：

- 公共桌面读取不需要登录；写（布局/块/页/便签/上传）必须是 `admin`，否则 `403`；
- 用户作用域读/写都要登录，否则 `401`；
- 错误统一为 `{"error": {"code": "...", "message": "..."}}`；
- 头像 > 2MB、壁纸 > 8MB 返回 `413`；非 png/jpeg/webp 返回 `415`；
- 只剩一页或页里还有块/便签时删页返回 `409`；重复块 id 返回 `409`。

## 与 Flutter Web 一起跑

```bash
flutter build web --release
cd server && .venv/Scripts/python run.py
# 打开 http://localhost:8000/ ，接口在同源 /api 下
```

只跑接口时用 `http://localhost:8000/api/health` 确认存活。
`server/data/` 目录是全部持久化数据，备份直接拷 `server/data/` 即可。
