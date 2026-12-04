"""统一错误：`{"error": {"code": "...", "message": "..."}}`。"""

from __future__ import annotations

from starlette import status

STATUS_CODES: dict[int, str] = {
    400: "invalid_argument",
    401: "unauthorized",
    403: "forbidden",
    404: "not_found",
    405: "method_not_allowed",
    409: "conflict",
    413: "payload_too_large",
    415: "unsupported_media_type",
    500: "internal",
}


class ApiError(Exception):
    """业务错误，由全局处理器转成统一 JSON。"""

    def __init__(self, status_code: int, code: str | None = None, message: str = "") -> None:
        super().__init__(message)
        self.status_code = status_code
        self.code = code or STATUS_CODES.get(status_code, "error")
        self.message = message or self.code

    # 常用快捷方式 -------------------------------------------------------
    @classmethod
    def bad_request(cls, message: str, code: str = "invalid_argument") -> "ApiError":
        return cls(status.HTTP_400_BAD_REQUEST, code, message)

    @classmethod
    def unauthorized(cls, message: str = "需要登录") -> "ApiError":
        return cls(status.HTTP_401_UNAUTHORIZED, "unauthorized", message)

    @classmethod
    def forbidden(cls, message: str = "没有权限") -> "ApiError":
        return cls(status.HTTP_403_FORBIDDEN, "forbidden", message)

    @classmethod
    def not_found(cls, message: str) -> "ApiError":
        return cls(status.HTTP_404_NOT_FOUND, "not_found", message)

    @classmethod
    def conflict(cls, message: str) -> "ApiError":
        return cls(status.HTTP_409_CONFLICT, "conflict", message)

    @classmethod
    def too_large(cls, message: str) -> "ApiError":
        return cls(413, "payload_too_large", message)
