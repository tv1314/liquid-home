<div align="center">

# Liquid Home

把 NAS、常用网站、卡片和便签，铺成一张能拖动的玻璃桌面。

Flutter Web · FastAPI · SQLite · Docker

</div>

Liquid Home 是一个自托管的 Web 桌面。前端用 Flutter Web 绘制，后端用 FastAPI + SQLite 保存桌面、账号和设置。它可以跑在本机，也可以直接打进 Docker 放到 NAS 上，不依赖第三方云服务。

## 界面

<div align="center">
  <img src="docs/screenshots/desktop-1440.png" alt="Liquid Home 桌面，1440×900" width="860">
</div>

| iPad 横屏 1024×768 | 手机 390×844 |
|:---:|:---:|
| <img src="docs/screenshots/tablet-1024.png" alt="iPad 横屏布局" width="420"> | <img src="docs/screenshots/mobile-390.png" alt="手机 4 列布局" width="210"> |

> 截图为演示数据，暗色主题。

## 功能

### 桌面

- 自由摆放：图标、卡片、便签拖到哪就放在哪，落点压到其他图标时自动往后挤，不会乱飞
- 多页桌面：鼠标滚轮、页码、边缘拖动或触摸横滑翻页
- 文件夹：把图标拖到一起合并，文件夹弹窗内可继续排序、移出、右键或长按管理
- 便签：自由拖动、缩放、改颜色/字号，支持标题和正文
- 断点布局：桌面 / 平板 / 手机按 12 / 16 / 20 / 4 列分别保存位置和大小
- 编辑模式：图标抖动、左上角删除，支持触摸长按进入

### 快捷方式与图标

- 添加网址时自动补全协议、按域名取色、生成名称
- favicon 由后端抓取并保存到本地：优先解析 `apple-touch-icon`、`<link rel="icon">` 和 PWA manifest，拿不到 ≥64px 的图标就显示品牌色首字，不把小图硬放大
- 图标、头像、壁纸都存在自己的服务器上，页面不直接请求第三方图标服务

### 卡片

- **时钟**：本地时间与日期
- **日历**：月视图，月末自动补齐
- **天气**：Open-Meteo 实时数据（城市地理编码、当前温度、天气、高低温、逐小时），10 分钟缓存
- **计算器**：独立小应用，删除后可从桌面右键菜单重新添加

### 搜索

- 输入时匹配桌面图标、快捷方式和文件夹内成员，点击结果直接打开
- 回车 / 搜索按钮始终交给当前搜索引擎（百度 / Bing / Google）
- 登录后记录网页搜索：聚焦空搜索框显示最近 10 条，点击回填并搜索；支持单条删除和清空
- 访客不记录、不展示搜索历史

### 账号与设置

- 首次初始化只有 `admin / 123456` 和一个空桌面，登录后可改账号和密码
- 设置分三组：
  - 个人设置：头像、昵称、账号密码
  - 偏好设置：显示搜索框、搜索引擎、显示日期胶囊
  - 外观设置：浅色/深色、内置壁纸、自定义图片、缩放、模糊
- 公共桌面与个人桌面分开；公共桌面只读，管理员可编辑
- 修改密码后其它会话失效，当前窗口保持登录

### 资源本地化

- 中文使用内置的 Noto Sans SC（按 GB2312 + 常用符号子集化，400/500/700 三个字重）
- CanvasKit 的 js/wasm 从本站 `/canvaskit` 加载，不访问 Flutter CDN 或 gstatic
- 图标抓取、上传、数据库都在本地，不依赖外部存储

## 快速开始

要求：Flutter 3.50+、Python 3.12。

```bash
flutter pub get
flutter build web --release

cd server
python -m venv .venv
.venv/Scripts/python -m pip install -r requirements.txt   # macOS/Linux 用 .venv/bin/python
.venv/Scripts/python run.py
```

打开 `http://localhost:8000/`，用 `admin / 123456` 登录，建议先到设置里改密码。

首次启动默认只有管理员和两个空白页。想要演示内容，用空库启动并设置：

```bash
LIQUID_SEED_DEMO=1 python run.py
```

前端热重载：

```bash
flutter run -d chrome --dart-define=LIQUID_API_BASE=http://127.0.0.1:8123
# 后端对应启动：LIQUID_PORT=8123 python run.py
```

## Docker 部署

镜像包含后端和已构建的前端，容器内监听 `8080`。

```bash
flutter build web --release       # 前端有改动时先构建
cp .env.example .env              # 按需修改端口、数据目录
docker compose up -d --build
```

默认访问 `http://<host>:8123`。常用变量：

| 变量 | 默认 | 说明 |
|---|---|---|
| `APP_PORT` | `8123` | 主机端口，容器内固定 8080 |
| `DATA_DIR` | `./data` | 主机数据目录，映射到容器 `/data` |
| `PUID` / `PGID` | `0` / `0` | 容器运行用户；NAS 上填 `id` 看到的 1000/1001 |
| `LIQUID_ADMIN_USERNAME` / `LIQUID_ADMIN_PASSWORD` | `admin` / `123456` | 仅空库首次启动生效 |
| `LIQUID_SECRET` | 空 | 留空会自动生成并存进数据库，重启后登录仍有效 |

容器内数据布局：

```
/data/database/liquid.db          SQLite 数据库
/data/upload/avatar/              头像
/data/upload/wallpaper/           壁纸
/data/upload/icons2/              后端抓取的网站图标
```

备份直接拷贝主机上的 `DATA_DIR`。服务带 healthcheck 和 `restart: unless-stopped`。

## 项目结构

```
lib/
  app.dart                  主题、路由入口
  core/                     玻璃组件、壁纸、平台适配（字体/触摸/上传）
  data/                     API、模型、布局、同步、设置、天气、编解码
  features/
    desktop/                桌面、拖放、菜单、页码
    blocks/                 图标、文件夹、卡片、链接编辑
    notes/                  便签层
    auth/                   登录
    settings/               设置面板
    apps/                   计算器、URL 弹窗、内嵌页
assets/fonts/               Noto Sans SC 子集
server/
  app/                      FastAPI 路由、SQLite 存储、图标抓取
  tests/                    后端接口测试
  run.py                    启动入口
web/                        index.html、flutter_bootstrap.js、PWA 图标
docs/后端接口文档.md         接口、字段、错误码与设计说明
docs/screenshots/           README 界面截图
```

## 接口

后端同时托管前端静态文件，接口前缀为 `/api`。完整字段和错误码见 [`docs/后端接口文档.md`](docs/后端接口文档.md)。

| 模块 | 接口 |
|---|---|
| 认证 | `POST /api/auth/login`、`GET /api/auth/me`、`POST /api/auth/logout`、`PUT /api/auth/account` |
| 桌面 | `GET/PUT /api/desktop`、页/块/便签的增删改查 |
| 设置 | `GET/PUT /api/settings` |
| 上传 | `POST /api/uploads`（头像 / 壁纸） |
| 图标 | `POST /api/icons`（抓取、转 PNG、本地缓存） |
| 搜索记录 | `GET/POST/DELETE /api/search-history` |
| 健康检查 | `GET /api/health` |

## 测试

```bash
flutter analyze
flutter test

cd server
.venv/Scripts/python -m pytest

# 真实后端联调（先启动后端）
flutter test test/api_live_test.dart --dart-define=LIQUID_LIVE=1
```

当前测试覆盖桌面布局、拖放与合并、断点、触摸翻页、搜索、设置、便签、图标迁移和同步冲突；后端覆盖认证、桌面、设置、上传、图标和搜索记录。

## 一些实现说明

- **保存冲突**：整份桌面保存带 `base_revision`，前端保存串行排队；另一个窗口改过时返回 `409`，前端重新加载，不用旧快照覆盖新布局
- **图标清晰度**：后端按站点声明找最大图标，ICO 用 Pillow 转 PNG；低于 64px 的图标不返回，前端用字母图标兜底
- **断点布局**：每个块和便签都有 `layouts`，键是列数（4/12/16/20），切换分辨率时先存旧断点再套新断点
- **媒体地址**：图标、头像、壁纸只存 `/media/...` 相对路径，启动时会把旧库里的绝对地址自动剥掉域名；反代或换端口不用改数据
- **离线资源**：`web/flutter_bootstrap.js` 把 CanvasKit 指到 `/canvaskit/`；字体随构建打进 `build/web`

## 已知限制

- 项目以 Web 为主，只在桌面浏览器和 iPad/手机浏览器上验证过。iPad Safari 上大半径毛玻璃和自定义壁纸的高模糊会明显增加 GPU 开销，壁纸模糊建议调低
- 天气依赖 Open-Meteo，断网时显示缓存或“正在获取天气”
- 没有内置 HTTPS 和反向代理；公网访问需要自己在 NAS 网关或 Nginx 上加一层
- SQLite + 单进程后端，适合个人或小范围使用

## 说明

这是一个个人项目，暂未附开源协议。界面里没有广告、统计脚本和第三方登录；你的桌面数据只在后端数据库和上传目录里。
