# AGENTS — Website

Applies to `apps/website/**` and supplements the root `AGENTS.md`.

## Site & Locale
- Canonical origin is `https://wasmoffice.dev`. URL is the sole locale authority.
- Phase 1 ships Simplified Chinese only (`/zh/`, `/zh/examples/`, `/zh/playground/`, `/zh/docs/`), with `/` redirecting to `/zh/`. Keep centralized `src/i18n/` modules so `en`, `ja`, `ko`, and `es` can be added later without moving Chinese routes.
- Do not fabricate benchmarks or present planned features (Go/Rust/Python/Swift bindings, AI review, collaboration, CLI) as already released.

## Architecture & Operations
- Astro + Starlight render static pages and docs; React islands handle interactive demos, examples, and playground.
- Keep `src/styles/website.css` (Tailwind v4) strictly on marketing/examples/playground pages; Starlight docs use pure CSS in `src/docs-brand.css`.
- Generated directories (`dist/`, `.astro/`, `.cloudflare/`, `public/wasmoffice/`) must stay ignored.
- Never deploy or mutate Cloudflare resources without explicit user authorization.

## Validation
- Run `bun run --filter @wasmoffice/website build` (includes `check:docs`, `typecheck`, Astro build, Pagefind index, internal-link validation, and Cloudflare Vite build).
