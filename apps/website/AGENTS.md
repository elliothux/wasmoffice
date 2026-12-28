# AGENTS — Website

Applies to `apps/website/**` and supplements the root `AGENTS.md`.

## Site & Locale
- Canonical origin is `https://wasmoffice.dev`. URL is the sole locale authority.
- Marketing, examples, and playground ship five locales (`en`, `zh`, `ja`, `ko`, `es`); docs ship `en` and `zh` (other locales fall back to `/en/docs/`). Root `/` redirects using `wasmoffice_locale` cookie and `Accept-Language`.
- Do not fabricate benchmarks or present unpublished/planned features as already released. Version `0.0.6` (ABI `20`) covers 21 npm packages, 9 public MoonBit modules, standalone CLI, collaboration, on-demand fonts (`@wasmoffice/fonts`), Vue/Svelte/Solid wrappers, and 9 language bindings (Go vanity `wasmoffice.dev/sdk` resolves tagged releases from `v0.0.6+`).

## Architecture & Operations
- Astro + Starlight render static pages and docs; React islands handle interactive demos, examples, and playground.
- Keep `src/styles/website.css` (Tailwind v4) strictly on marketing/examples/playground pages; Starlight docs use pure CSS in `src/docs-brand.css`.
- Generated directories (`dist/`, `.astro/`, `.cloudflare/`, `public/wasmoffice/`) must stay ignored.
- Never deploy or mutate Cloudflare resources without explicit user authorization.

## Validation
- Run `bun run --filter @wasmoffice/website build` (includes `check:docs`, `typecheck`, Astro build, Pagefind index, internal-link validation, and Cloudflare Vite build).
