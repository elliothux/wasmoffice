---
title: Deployment & CSP
description: Configure MIME types, cache headers, same-origin CSP, and styleNonce for safe Shadow DOM and WasmGC execution.
---

## MIME types and caching

Static hosts (such as Cloudflare Workers / R2, Nginx, or object storage) should respond with these headers:

```http
/*.wasm
  Content-Type: application/wasm
  Cache-Control: public, max-age=3600

/wasmoffice/assets.manifest.json
  Content-Type: application/json; charset=utf-8
  Cache-Control: no-cache
```

Keep unhashed manifest entrypoints revalidating, while versioned or hashed chunks can use long-lived immutable caching. If you serve the slimmed offline fallback font (`LiberationSans-Regular.ttf`) instead of passing `--no-fonts`, revalidate `/wasmoffice/fonts/fonts.manifest.json` with `Cache-Control: no-cache` as well.

## Strict CSP policy

The following same-origin policy is verified in Chrome:

```http
Content-Security-Policy: default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'nonce-<per-response-nonce>'; connect-src 'self'; worker-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; font-src 'self'
```

Generate a fresh `nonce` on every HTML response and pass the same value to the editor `styleNonce` option for Shadow DOM styles and Base UI popovers. On-demand `collaboration.wasm` and `*-import.wasm` modules use the same `/*.wasm` MIME and cache rules; add your collaboration server origin (`wss://...`) to `connect-src` when enabling real-time collaboration. When loading official font packs or hosted site fonts from `https://fonts.wasmoffice.dev` (as `wasmoffice.dev` does), include `https://fonts.wasmoffice.dev` in both `connect-src` and `font-src`.

## Remote HTTP Range documents

All four editors accept `{ name, url }` to open remote documents. The server must:

1. Respond to `Range: bytes=0-0` probes with `206`, exact range, total length, and a strong `ETag`.
2. Disable gzip/br compression on range responses (keep `identity` encoding).
3. For cross-origin requests, allow `Range` / `If-Match` headers and expose `Content-Range`, `ETag`, and `Content-Encoding`.

See [Engine Loading & Recovery](/en/docs/sdks/runtime/).
