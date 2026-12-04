"""运维命令：建用户、改密码、列用户。

用法：
  python -m app.cli list-users
  python -m app.cli create-user <用户名> <密码> [--nickname 昵称] [--role admin|user]
  python -m app.cli set-password <用户名> <新密码>
"""

from __future__ import annotations

import argparse
import sys

from .config import load_config
from .db import Database
from .errors import ApiError
from .store import Store


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    commands = parser.add_subparsers(dest="command", required=True)

    create = commands.add_parser("create-user", help="新建用户（同时初始化其桌面）")
    create.add_argument("username")
    create.add_argument("password")
    create.add_argument("--nickname", default=None)
    create.add_argument("--role", choices=["admin", "user"], default="user")

    password = commands.add_parser("set-password", help="修改密码并吊销旧登录")
    password.add_argument("username")
    password.add_argument("password")

    commands.add_parser("list-users", help="列出所有用户")

    args = parser.parse_args(argv)
    config = load_config()
    store = Store(Database(config.db_path), config)
    store.init()

    try:
        if args.command == "create-user":
            user = store.create_user(
                args.username,
                args.password,
                nickname=args.nickname,
                role=args.role,
            )
            print(f"已创建 {user['username']}（id={user['id']}, role={user['role']}）")
        elif args.command == "set-password":
            store.set_password(args.username, args.password)
            print(f"已更新 {args.username} 的密码，旧 token 已失效")
        else:
            for user in store.list_users():
                print(f"{user['id']}\t{user['username']}\t{user['role']}\t{user['nickname']}")
    except ApiError as exc:
        print(f"失败[{exc.status_code} {exc.code}] {exc.message}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
