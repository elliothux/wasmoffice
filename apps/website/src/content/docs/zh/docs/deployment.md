---
title: 部署与 CSP 配置
description: 配置 MIME 类型、缓存头、同源 CSP 与 styleNonce，保障 Shadow DOM 与 WasmGC 安全运行。
---

## MIME 类型与缓存策略

静态托管服务器（如 Cloudflare Workers / R2、Nginx 或对象存储）需要正确响应以下头：

```http
/*.wasm
  Content-Type: application/wasm
  Cache-Control: public, max-age=3600

/wasmoffice/assets.manifest.json
  Content-Type: application/json; charset=utf-8
  Cache-Control: no-cache
```

不带内容哈希的入口清单应保持重新验证；带版本或哈希的分块资产可以长期不可变缓存。若未传入 `--no-fonts` 而随站托管精简离线兜底字体（`LiberationSans-Regular.ttf`），也请为 `/wasmoffice/fonts/fonts.manifest.json` 配置 `Cache-Control: no-cache`。

## 严格 CSP 策略

同源部署已在 Chrome 下验证以下策略：

```http
Content-Security-Policy: default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'nonce-<per-response-nonce>'; connect-src 'self'; worker-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; font-src 'self'
```

服务端为每次 HTML 响应生成新的 `nonce`，并将同一个值传给编辑器 `styleNonce` 选项，供 Shadow DOM 样式与 Base UI 弹层使用。按需加载的 `collaboration.wasm` 与 `*-import.wasm` 沿用相同的 `/*.wasm` MIME 与缓存策略；启用实时协作时请在 `connect-src` 中放行协作服务域名（`wss://...`）。当像 `wasmoffice.dev` 一样从 `https://fonts.wasmoffice.dev` 加载官方字体包或站点字体时，请在 `connect-src` 与 `font-src` 中同时放行 `https://fonts.wasmoffice.dev`。

## 远程 HTTP 区间文档

四格式编辑器支持传入 `{ name, url }` 打开远程文档。服务端需满足：

1. 响应 `Range: bytes=0-0` 探针并返回 `206`、精确区间、总长度和强 `ETag`。
2. 禁止对区间响应使用 gzip/br 压缩（需保持 `identity` 编码）。
3. 跨域场景需允许 `Range`/`If-Match` 请求头并暴露 `Content-Range`、`ETag`、`Content-Encoding`。

详见 [引擎加载与崩溃恢复](/zh/docs/sdks/runtime/)。
