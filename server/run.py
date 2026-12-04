"""启动入口：`python run.py`。

环境变量（都有默认值，见 app/config.py）：
  LIQUID_HOST / LIQUID_PORT / LIQUID_DB / LIQUID_UPLOADS /
  LIQUID_ADMIN_USERNAME / LIQUID_ADMIN_PASSWORD / LIQUID_SECRET
"""

from __future__ import annotations

import os

import uvicorn

from app.config import load_config
from app.main import create_app


def main() -> None:
    host = os.environ.get("LIQUID_HOST", "0.0.0.0")
    port = int(os.environ.get("LIQUID_PORT", "8000"))
    uvicorn.run(create_app(load_config()), host=host, port=port)


if __name__ == "__main__":
    main()
