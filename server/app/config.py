"""运行配置：全部来自环境变量，缺省值适合本机开发。"""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

SERVER_DIR = Path(__file__).resolve().parent.parent
REPO_DIR = SERVER_DIR.parent


def _env(name: str, default: str) -> str:
    value = os.environ.get(name)
    return default if value is None or value == "" else value


def _env_int(name: str, default: int) -> int:
    try:
        return int(_env(name, str(default)))
    except ValueError:
        return default


def _split_csv(value: str) -> tuple[str, ...]:
    items = tuple(part.strip() for part in value.split(",") if part.strip())
    return items or ("*",)


@dataclass
class Config:
    """一份配置实例 = 一个后端进程的存储位置与账号策略。"""

    db_path: Path = field(
        default_factory=lambda: Path(_env("LIQUID_DB", str(SERVER_DIR / "data" / "liquid.db")))
    )
    upload_dir: Path = field(
        default_factory=lambda: Path(
            _env("LIQUID_UPLOADS", str(SERVER_DIR / "data" / "uploads"))
        )
    )

    # 留空时在数据库 meta 表中自动生成并复用，重启后旧 token 仍然有效。
    secret: str | None = field(default_factory=lambda: os.environ.get("LIQUID_SECRET") or None)
    token_ttl_seconds: int = field(
        default_factory=lambda: _env_int("LIQUID_TOKEN_TTL", 30 * 24 * 3600)
    )

    admin_username: str = field(
        default_factory=lambda: _env("LIQUID_ADMIN_USERNAME", "admin")
    )
    admin_password: str = field(
        default_factory=lambda: _env("LIQUID_ADMIN_PASSWORD", "123456")
    )
    admin_nickname: str = field(
        default_factory=lambda: _env("LIQUID_ADMIN_NICKNAME", "管理员")
    )

    cors_origins: tuple[str, ...] = field(
        default_factory=lambda: _split_csv(_env("LIQUID_CORS_ORIGINS", "*"))
    )

    # 存在时把 Flutter Web 构建产物挂在 / 上，一条命令同时提供前端与接口。
    web_root: Path | None = field(
        default_factory=lambda: Path(_env("LIQUID_WEB_ROOT", str(REPO_DIR / "build" / "web")))
    )

    # 首次创建公共桌面 / 新用户桌面时写入演示内容。
    seed_demo: bool = field(
        default_factory=lambda: _env("LIQUID_SEED_DEMO", "0") not in {"0", "false", "no"}
    )

    max_avatar_bytes: int = 2 * 1024 * 1024
    max_wallpaper_bytes: int = 8 * 1024 * 1024


def load_config() -> Config:
    return Config()
