# wasmoffice Website & Docs

Developer website (`en`, `zh`, `ja`, `ko`, `es`), embedded 4-format demo, interactive examples/playground with English sample files and source viewer, and Starlight documentation (`en`, `zh`, with other locales falling back to English) for `https://wasmoffice.dev`.

## Commands

```sh
bun run website:prepare   # Copy SHA-256 verified Wasm/Worker/font assets + generate English sample files
bun run website:dev       # Start local Astro dev server at http://127.0.0.1:4173/
bun run website:build     # check:docs + typecheck + astro build + Pagefind + vite worker build
bun run website:preview   # Preview the production static build
bun run website:deploy    # Build and deploy Worker + static assets via cf CLI
```

> Note: Run `bun run build` from the repository root first so `@wasmoffice/*` workspace packages and WasmGC engines are built.

## Cloudflare Workers Builds

- Branch: `release`
- Root directory: `apps/website`
- Build command: `bash scripts/ci-build.sh`
- Deploy command: `bunx --no-install cf deploy --prebuilt --mode production`
- Custom domain: `wasmoffice.dev` (declared in `cloudflare.config.ts`)
- Root `/` locale detection runs at the edge in `src/worker.ts` using `wasmoffice_locale` cookie and `Accept-Language`.
- `/wasmoffice.git` (and subpaths) issues an HTTP `307` redirect to `https://github.com/elliothux/wasmoffice-swift.git` for SwiftPM Git Smart HTTP.
- `/sdk` (and subpaths) serves the Go 1.25 4-field `go-import` vanity metadata for `?go-get=1` (mapping `wasmoffice.dev/sdk` to `bindings/go`) and redirects browser visits to `https://pkg.go.dev/wasmoffice.dev/sdk`.
