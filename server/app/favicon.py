"""抓取网站高清图标并落盘到 upload 目录，供前端本地加载。

优先级：
1. 首页 `<link rel="icon|apple-touch-icon">` 中声明尺寸最大的图标
2. PWA manifest 里的图标
3. 常见固定路径（apple-touch-icon / android-chrome 等）
4. 最后才是 `/favicon.ico`

只接受最小边 ≥64px 的图标；否则不返回 URL，前端改用品牌色首字，
避免把小图标硬放大导致发糊。
"""

from __future__ import annotations

import hashlib
import json
import time
from dataclasses import dataclass
from html.parser import HTMLParser
from io import BytesIO
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, urlopen

from PIL import Image

MAX_BYTES = 2 * 1024 * 1024
MIN_ICON_SIZE = 64
TIMEOUT = 6
CACHE_DAYS = 7
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/120.0 Safari/537.36"
)


class FaviconError(Exception):
    pass


class InvalidIconUrl(FaviconError):
    pass


@dataclass
class FetchResult:
    rel_path: str | None
    width: int | None
    height: int | None
    cached: bool
    low_resolution: bool
    reason: str | None = None


class _IconHTMLParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.icons: list[tuple[str, str]] = []
        self.manifest: str | None = None
        self.base_href: str | None = None

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        values = {key.lower(): (value or "") for key, value in attrs}
        if tag == "base" and values.get("href"):
            self.base_href = values["href"]
        if tag != "link":
            return
        rel = values.get("rel", "").lower()
        href = values.get("href", "").strip()
        if not href:
            return
        if "manifest" in rel and self.manifest is None:
            self.manifest = href
        if "icon" in rel or "apple-touch-icon" in rel:
            self.icons.append((href, values.get("sizes", "")))


def fetch_favicon(upload_dir: Path, raw_url: str) -> FetchResult:
    parts = urlsplit(
        raw_url.strip() if "://" in raw_url else f"https://{raw_url.strip()}"
    )
    if parts.scheme not in ("http", "https") or not parts.hostname:
        raise InvalidIconUrl("不是有效的 http(s) 地址")

    netloc = parts.netloc.rsplit("@", 1)[-1]
    key = hashlib.sha1(netloc.encode("utf-8")).hexdigest()[:16]
    icons_dir = Path(upload_dir) / "icons2"
    icons_dir.mkdir(parents=True, exist_ok=True)

    cached = icons_dir / f"{key}.png"
    if cached.exists() and cached.stat().st_size > 0:
        size = _png_size(cached.read_bytes())
        if size is not None and min(size) >= MIN_ICON_SIZE:
            return FetchResult(f"icons2/{cached.name}", size[0], size[1], True, False)

    low_marker = icons_dir / f"{key}.low.json"
    if low_marker.exists():
        try:
            meta = json.loads(low_marker.read_text(encoding="utf-8"))
            if _marker_fresh(low_marker):
                return FetchResult(
                    None,
                    meta.get("width"),
                    meta.get("height"),
                    True,
                    True,
                    "low_resolution",
                )
        except (OSError, ValueError):
            pass

    base = f"{parts.scheme}://{netloc}"
    candidates = _collect_candidates(base)

    best: tuple[int, int] | None = None
    for candidate in candidates:
        try:
            data = _download(candidate)
        except Exception:
            continue
        png = _to_png(data)
        if png is None:
            continue
        size = _png_size(png)
        if size is None:
            continue
        width, height = size
        if min(width, height) >= MIN_ICON_SIZE:
            cached.write_bytes(png)
            low_marker.unlink(missing_ok=True)
            return FetchResult(f"icons2/{cached.name}", width, height, False, False)
        if best is None or min(width, height) > min(best):
            best = (width, height)

    if best is not None:
        low_marker.write_text(
            json.dumps({"width": best[0], "height": best[1]}),
            encoding="utf-8",
        )
        return FetchResult(None, best[0], best[1], False, True, "low_resolution")
    return FetchResult(None, None, None, False, False, "not_found")


def _collect_candidates(base: str) -> list[str]:
    candidates: list[tuple[int, str]] = []
    pages = [f"{base}/"]
    if base.startswith("https://"):
        pages.append(f"http://{base[len('https://'):]}/")

    parsed: _IconHTMLParser | None = None
    document_base = pages[0]
    for page in pages:
        try:
            html = _download(page)
        except Exception:
            continue
        try:
            candidate_parser = _IconHTMLParser()
            candidate_parser.feed(html.decode("utf-8", "ignore"))
        except Exception:
            continue
        parsed = candidate_parser
        document_base = (
            urljoin(page, parsed.base_href) if parsed.base_href else page
        )
        break

    if parsed is not None:
        for href, sizes in parsed.icons:
            fallback = 180 if "apple-touch-icon" in href else 0
            candidates.append(
                (_score_sizes(sizes, fallback), urljoin(document_base, href))
            )
        if parsed.manifest:
            manifest_url = urljoin(document_base, parsed.manifest)
            try:
                manifest = json.loads(
                    _download(manifest_url).decode("utf-8", "ignore")
                )
                for icon in manifest.get("icons", []):
                    src = icon.get("src")
                    if not src:
                        continue
                    candidates.append(
                        (
                            _score_sizes(icon.get("sizes", ""), 0),
                            urljoin(manifest_url, src),
                        )
                    )
            except Exception:
                pass

    for path, score in (
        ("/apple-touch-icon.png", 180),
        ("/apple-touch-icon-precomposed.png", 180),
        ("/android-chrome-192x192.png", 192),
        ("/favicon-32x32.png", 32),
    ):
        candidates.append((score, f"{base}{path}"))
    candidates.append((16, f"{base}/favicon.ico"))

    seen: set[str] = set()
    result: list[str] = []
    for _score, url in sorted(candidates, key=lambda item: item[0], reverse=True):
        if url in seen:
            continue
        seen.add(url)
        result.append(url)
    return result[:12]


def _score_sizes(raw: str, fallback: int) -> int:
    best = fallback
    for part in raw.lower().replace(",", " ").split():
        if "x" not in part:
            continue
        left = part.split("x", 1)[0]
        try:
            best = max(best, int(left))
        except ValueError:
            continue
    return best


def _marker_fresh(path: Path) -> bool:
    return (time.time() - path.stat().st_mtime) < CACHE_DAYS * 86400


def _download(url: str) -> bytes:
    request = Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "text/html,image/png,image/x-icon,image/jpeg,image/webp,image/*;q=0.8,*/*;q=0.5",
        },
    )
    with urlopen(request, timeout=TIMEOUT) as response:
        if response.status != 200:
            raise FaviconError(f"HTTP {response.status}")
        data = response.read(MAX_BYTES + 1)
    if not data or len(data) > MAX_BYTES:
        raise FaviconError("图标为空或过大")
    return data


def _to_png(data: bytes) -> bytes | None:
    try:
        with Image.open(BytesIO(data)) as image:
            image.load()
            frame = image.convert("RGBA")
            out = BytesIO()
            frame.save(out, format="PNG")
            return out.getvalue()
    except Exception:
        return None


def _png_size(data: bytes) -> tuple[int, int] | None:
    if len(data) < 24 or data[12:16] != b"IHDR":
        return None
    width = int.from_bytes(data[16:20], "big")
    height = int.from_bytes(data[20:24], "big")
    if width <= 0 or height <= 0:
        return None
    return width, height
