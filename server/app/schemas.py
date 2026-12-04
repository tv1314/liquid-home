"""请求/响应模型（Pydantic v2）。

字段名与 `lib/data/*.dart` 的 `toJson()` 完全一致，前端无需任何改动。
"""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

ItemKind = Literal["link", "app", "folder"]
IconMode = Literal["material", "favicon", "letter"]
OpenMode = Literal["newTab", "dialog"]
WidgetType = Literal["clock", "weather", "calendar", "news"]
Scope = Literal["user", "public"]
WallpaperFit = Literal["fill", "cover", "contain", "tile"]


class ItemIn(BaseModel):
    """图标 / 内建应用 / 文件夹（children 仅文件夹使用）。"""

    model_config = ConfigDict(extra="ignore")

    id: str | None = None
    name: str = Field(default="", max_length=120)
    url: str = Field(default="", max_length=2048)
    kind: ItemKind = "link"
    icon_mode: IconMode = "material"
    icon_url: str | None = Field(default=None, max_length=2048)
    color: int = Field(default=0xFF5B6CFF, ge=0, le=0xFFFFFFFF)
    open_mode: OpenMode = "newTab"
    app_key: str | None = Field(default=None, max_length=64)
    children: list["ItemIn"] = Field(default_factory=list)

    @field_validator("children")
    @classmethod
    def _no_deep_nesting(cls, value: list["ItemIn"]) -> list["ItemIn"]:
        if any(child.children for child in value):
            raise ValueError("文件夹不能嵌套")
        return value

    def to_json(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "name": self.name,
            "url": self.url,
            "kind": self.kind,
            "icon_mode": self.icon_mode,
            "icon_url": self.icon_url,
            "color": self.color,
            "open_mode": self.open_mode,
            "app_key": self.app_key,
            "children": [child.to_json() for child in self.children],
        }


class BlockIn(BaseModel):
    """`POST /api/blocks` 的 body，结构同 `GET /api/desktop` 里的 block。"""

    model_config = ConfigDict(extra="ignore")

    id: str | None = Field(default=None, max_length=64)
    page: int = Field(default=0, ge=0, le=4096)
    kind: Literal["icon", "widget"]
    x: int = Field(default=0, ge=0, le=512)
    y: int = Field(default=0, ge=0, le=4096)
    w: int = Field(default=1, ge=1, le=64)
    h: int = Field(default=1, ge=1, le=64)
    layouts: dict[str, list[int]] = Field(default_factory=dict)
    item: ItemIn | None = None
    widget_type: WidgetType | None = None
    config: dict[str, Any] = Field(default_factory=dict)

    @model_validator(mode="after")
    def _check(self) -> "BlockIn":
        if self.kind == "icon" and self.item is None:
            raise ValueError("kind=icon 时必须提供 item")
        if self.kind == "widget" and self.widget_type is None:
            raise ValueError("kind=widget 时必须提供 widget_type")
        return self

    @field_validator("layouts")
    @classmethod
    def _layouts(cls, value: dict[str, list[int]]) -> dict[str, list[int]]:
        return normalize_layouts(value)


class BlockPatch(BaseModel):
    """`PUT /api/blocks/{id}`：只提交要改的字段。"""

    model_config = ConfigDict(extra="ignore")

    page: int | None = Field(default=None, ge=0, le=4096)
    x: int | None = Field(default=None, ge=0, le=512)
    y: int | None = Field(default=None, ge=0, le=4096)
    w: int | None = Field(default=None, ge=1, le=64)
    h: int | None = Field(default=None, ge=1, le=64)
    layouts: dict[str, list[int]] | None = None
    item: ItemIn | None = None
    widget_type: WidgetType | None = None
    config: dict[str, Any] | None = None

    @field_validator("layouts")
    @classmethod
    def _layouts(cls, value: dict[str, list[int]] | None) -> dict[str, list[int]] | None:
        return None if value is None else normalize_layouts(value)


class LayoutBlockIn(BaseModel):
    model_config = ConfigDict(extra="ignore")

    id: str = Field(min_length=1, max_length=64)
    page: int = Field(default=0, ge=0, le=4096)
    x: int = Field(ge=0, le=512)
    y: int = Field(ge=0, le=4096)
    w: int = Field(ge=1, le=64)
    h: int = Field(ge=1, le=64)


class LayoutSaveIn(BaseModel):
    columns: int = Field(default=12, ge=1, le=64)
    blocks: list[LayoutBlockIn] = Field(min_length=1)


class MergeIn(BaseModel):
    member_ids: list[str] = Field(min_length=1, max_length=64)
    name: str | None = Field(default=None, max_length=120)


class NoteIn(BaseModel):
    model_config = ConfigDict(extra="ignore")

    id: str | None = Field(default=None, max_length=64)
    page: int = Field(default=0, ge=0, le=4096)
    x: float = Field(ge=-0.05, le=1.05)
    y: float = Field(ge=-0.05, le=1.05)
    w: float = Field(gt=0, le=1.05)
    h: float = Field(gt=0, le=1.05)
    title: str = Field(default="", max_length=200)
    text: str = Field(default="", max_length=4000)
    color_index: int = Field(default=0, ge=0, le=7)
    font_size: float = Field(default=15, ge=6, le=96)
    locked: bool = False
    z: int | None = Field(default=None, ge=0, le=100000)
    layouts: dict[str, list[float]] = Field(default_factory=dict)

    @field_validator("layouts")
    @classmethod
    def _layouts(cls, value: dict[str, list[float]]) -> dict[str, list[float]]:
        return normalize_note_layouts(value)


class NotePatch(BaseModel):
    model_config = ConfigDict(extra="ignore")

    page: int | None = Field(default=None, ge=0, le=4096)
    x: float | None = Field(default=None, ge=-0.05, le=1.05)
    y: float | None = Field(default=None, ge=-0.05, le=1.05)
    w: float | None = Field(default=None, gt=0, le=1.05)
    h: float | None = Field(default=None, gt=0, le=1.05)
    title: str | None = Field(default=None, max_length=200)
    text: str | None = Field(default=None, max_length=4000)
    color_index: int | None = Field(default=None, ge=0, le=7)
    font_size: float | None = Field(default=None, ge=6, le=96)
    locked: bool | None = None
    z: int | None = Field(default=None, ge=0, le=100000)
    layouts: dict[str, list[float]] | None = None

    @field_validator("layouts")
    @classmethod
    def _layouts(
        cls, value: dict[str, list[float]] | None
    ) -> dict[str, list[float]] | None:
        return None if value is None else normalize_note_layouts(value)


class LoginIn(BaseModel):
    username: str = Field(min_length=1, max_length=64)
    password: str = Field(min_length=1, max_length=128)


class SearchHistoryIn(BaseModel):
    model_config = ConfigDict(extra="ignore")

    query: str = Field(min_length=1, max_length=80)

    @field_validator("query")
    @classmethod
    def _normalize(cls, value: str) -> str:
        query = value.strip()
        if not query:
            raise ValueError("搜索内容不能为空")
        return query


class IconFetchIn(BaseModel):
    model_config = ConfigDict(extra="ignore")

    url: str = Field(min_length=1, max_length=2048)


class AccountUpdateIn(BaseModel):
    """修改登录账号 / 密码：必须带当前密码。"""

    model_config = ConfigDict(extra="ignore")

    username: str | None = Field(default=None, min_length=1, max_length=32)
    password: str | None = Field(default=None, min_length=6, max_length=128)
    current_password: str = Field(min_length=1, max_length=128)


class SettingsIn(BaseModel):
    """`AppSettings.toJson()` 的镜像；PUT 为整体覆盖。"""

    model_config = ConfigDict(extra="ignore")

    light_mode: bool = False
    show_date_pill: bool = True
    show_search: bool = True
    wallpaper_index: int = Field(default=0, ge=0, le=3)
    custom_wallpaper_url: str | None = Field(default=None, max_length=4_000_000)
    wallpaper_fit: WallpaperFit = "cover"
    wallpaper_blur: float = Field(default=0, ge=0, le=24)
    nickname: str = Field(default="管理员", max_length=64)
    avatar_index: int = Field(default=0, ge=0, le=5)
    avatar_image: str | None = Field(default=None, max_length=4_000_000)
    search_engine: Literal["bing", "baidu", "google"] = "bing"

    def to_json(self) -> dict[str, Any]:
        return {
            "light_mode": self.light_mode,
            "show_date_pill": self.show_date_pill,
            "show_search": self.show_search,
            "wallpaper_index": self.wallpaper_index,
            "custom_wallpaper_url": self.custom_wallpaper_url,
            "wallpaper_fit": self.wallpaper_fit,
            "wallpaper_blur": self.wallpaper_blur,
            "nickname": self.nickname,
            "avatar_index": self.avatar_index,
            "avatar_image": self.avatar_image,
            "search_engine": self.search_engine,
        }


class PageRef(BaseModel):
    model_config = ConfigDict(extra="ignore")

    index: int = Field(default=0, ge=0, le=4096)


class DesktopSaveIn(BaseModel):
    """整份桌面覆盖保存（前端联调用的批量写入口）。

    与 `GET /api/desktop` 的响应结构一致；`base_revision` 是客户端加载时的版本号，
    与当前版本不一致时返回 409，避免另一个窗口用旧快照覆盖新布局。
    """

    model_config = ConfigDict(extra="ignore")

    columns: int = Field(default=12, ge=1, le=64)
    pages: list[PageRef] = Field(default_factory=list)
    blocks: list[BlockIn] = Field(default_factory=list)
    notes: list[NoteIn] = Field(default_factory=list)
    base_revision: int | None = Field(default=None, ge=0)


def normalize_note_layouts(raw: dict[str, Any]) -> dict[str, list[float]]:
    """便签的断点布局：`{"12": [x, y, w, h]}`，坐标按 0–1 归一化。"""
    result: dict[str, list[float]] = {}
    for key, value in raw.items():
        try:
            columns = int(key)
        except (TypeError, ValueError) as exc:
            raise ValueError(f"layouts 的键必须是列数，收到 {key!r}") from exc
        if not 1 <= columns <= 64:
            raise ValueError(f"layouts 的列数 {columns} 超出范围 1–64")
        if not isinstance(value, (list, tuple)) or len(value) != 4:
            raise ValueError(f"layouts[{key}] 必须是 [x, y, w, h]")
        try:
            x, y, w, h = (float(item) for item in value)
        except (TypeError, ValueError) as exc:
            raise ValueError(f"layouts[{key}] 必须是 4 个数字") from exc
        if not (-0.05 <= x <= 1.05 and -0.05 <= y <= 1.05):
            raise ValueError(f"layouts[{key}] 的位置超出范围")
        if not (0 < w <= 1.05 and 0 < h <= 1.05):
            raise ValueError(f"layouts[{key}] 的尺寸超出范围")
        result[str(columns)] = [x, y, w, h]
    return result


def normalize_layouts(raw: dict[str, Any]) -> dict[str, list[int]]:
    """把 `{"12": [x, y, w, h]}` 规范化（键转 int 再转回字符串、校验四元组）。"""
    result: dict[str, list[int]] = {}
    for key, value in raw.items():
        try:
            columns = int(key)
        except (TypeError, ValueError) as exc:
            raise ValueError(f"layouts 的键必须是列数，收到 {key!r}") from exc
        if not 1 <= columns <= 64:
            raise ValueError(f"layouts 的列数 {columns} 超出范围 1–64")
        if not isinstance(value, (list, tuple)) or len(value) != 4:
            raise ValueError(f"layouts[{key}] 必须是 [x, y, w, h]")
        try:
            x, y, w, h = (int(item) for item in value)
        except (TypeError, ValueError) as exc:
            raise ValueError(f"layouts[{key}] 必须是 4 个整数") from exc
        if x < 0 or y < 0 or w < 1 or h < 1:
            raise ValueError(f"layouts[{key}] 的坐标/尺寸不合法")
        result[str(columns)] = [x, y, w, h]
    return result
