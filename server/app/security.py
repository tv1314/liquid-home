"""口令哈希与 JWT（HS256，仅用标准库）。

Token 结构对齐接口文档：`Authorization: Bearer <jwt>`；payload 里带 `jti`，
会话记录落库，因此 `POST /api/auth/logout` 能真正吊销。
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
import time
from typing import Any

PBKDF2_ITERATIONS = 120_000
_DUMMY_HASH = "pbkdf2_sha256$120000$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"


class TokenError(Exception):
    pass


# ---------------------------------------------------------------------------
# 口令
# ---------------------------------------------------------------------------


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PBKDF2_ITERATIONS)
    return "pbkdf2_sha256${}${}${}".format(
        PBKDF2_ITERATIONS,
        _b64e(salt),
        _b64e(digest),
    )


def verify_password(password: str, encoded: str | None) -> bool:
    if not encoded:
        # 用户不存在时也跑一次哈希，避免用响应时间判断账号是否存在。
        _verify(password, _DUMMY_HASH)
        return False
    return _verify(password, encoded)


def _verify(password: str, encoded: str) -> bool:
    try:
        algorithm, iterations, salt_b64, digest_b64 = encoded.split("$")
        if algorithm != "pbkdf2_sha256":
            return False
        salt = _b64d(salt_b64)
        expected = _b64d(digest_b64)
        actual = hashlib.pbkdf2_hmac(
            "sha256", password.encode("utf-8"), salt, int(iterations)
        )
    except (ValueError, TypeError):
        return False
    return hmac.compare_digest(actual, expected)


# ---------------------------------------------------------------------------
# JWT
# ---------------------------------------------------------------------------


def _b64e(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def _b64d(value: str) -> bytes:
    padding = "=" * (-len(value) % 4)
    return base64.urlsafe_b64decode(value + padding)


def _sign(signing_input: str, secret: str) -> str:
    digest = hmac.new(secret.encode("utf-8"), signing_input.encode("ascii"), hashlib.sha256).digest()
    return _b64e(digest)


def encode_token(user_id: int, jti: str, secret: str, ttl_seconds: int) -> tuple[str, int]:
    issued = int(time.time())
    expires = issued + max(1, ttl_seconds)
    header = {"alg": "HS256", "typ": "JWT"}
    payload: dict[str, Any] = {
        "sub": str(user_id),
        "jti": jti,
        "iat": issued,
        "exp": expires,
    }
    signing_input = "{}.{}".format(
        _b64e(json.dumps(header, separators=(",", ":")).encode("utf-8")),
        _b64e(json.dumps(payload, separators=(",", ":")).encode("utf-8")),
    )
    return f"{signing_input}.{_sign(signing_input, secret)}", expires


def decode_token(token: str, secret: str) -> dict[str, Any]:
    try:
        header_b64, payload_b64, signature = token.split(".")
    except ValueError as exc:
        raise TokenError("token 格式错误") from exc
    signing_input = f"{header_b64}.{payload_b64}"
    if not hmac.compare_digest(_sign(signing_input, secret), signature):
        raise TokenError("签名不匹配")
    try:
        header = json.loads(_b64d(header_b64))
        payload = json.loads(_b64d(payload_b64))
    except (ValueError, TypeError) as exc:
        raise TokenError("token 内容损坏") from exc
    if header.get("alg") != "HS256":
        raise TokenError("不支持的签名算法")
    if not isinstance(payload, dict) or "sub" not in payload or "jti" not in payload:
        raise TokenError("token 缺少字段")
    try:
        if int(payload.get("exp", 0)) <= int(time.time()):
            raise TokenError("token 已过期")
    except (TypeError, ValueError) as exc:
        raise TokenError("token 过期时间无效") from exc
    return payload


def new_jti() -> str:
    return secrets.token_hex(16)
