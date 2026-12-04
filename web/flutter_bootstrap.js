{{flutter_js}}
{{flutter_build_config}}

// CanvasKit 使用同源目录，避免从 gstatic 拉取。
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "/canvaskit/",
  },
});
