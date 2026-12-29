# `@wasmoffice/fonts`

Font manifest validation (`fonts.manifest.json` v1), single-flight `FontHub` coordination, bounded caching, and thin browser, Node.js, and DSH host font source adapters for `wasmoffice`.

## Entry Points

- `@wasmoffice/fonts`: `parseFontManifestV1`, `validateFetchedFontBytes`, `FontHub`, `bundledCoreFonts`, `officialFontPacks`, `OFFICIAL_FONT_ORIGIN`, `OFFICIAL_FONT_PACK_VERSION`, `OFFICIAL_FONT_PACK_IDS`, `OFFICIAL_FONT_PACK_DIGESTS`, `httpFontPack`, `browserLocalFonts`, `createBrowserFontCache`, `createMemoryFontCache`, and budget defaults (`DEFAULT_BROWSER_FONT_BUDGET`, `DEFAULT_NODE_FONT_BUDGET`).

## Official Optional Font Packs (Opt-In)

`officialFontPacks()` stays strictly offline by default. When callers explicitly configure `OFFICIAL_FONT_ORIGIN` (`https://fonts.wasmoffice.dev`) and `OFFICIAL_FONT_PACK_VERSION` (`1.0.0`), the SDK automatically verifies each `fonts.manifest.json` against its built-in `OFFICIAL_FONT_PACK_DIGESTS` SHA-256 anchor:

```ts
import {
  OFFICIAL_FONT_ORIGIN,
  OFFICIAL_FONT_PACK_VERSION,
  officialFontPacks,
} from "@wasmoffice/fonts";

const source = officialFontPacks({
  origin: OFFICIAL_FONT_ORIGIN,
  version: OFFICIAL_FONT_PACK_VERSION,
  packs: ["office-latin-metrics", "cjk-sc", "emoji-color"],
});
```

Available v1.0.0 packs (`SIL OFL-1.1`, `OS/2.fsType == 0`): `office-latin-metrics`, `cjk-sc`, `emoji-color`, `cjk-tc`, `cjk-jp`, `cjk-kr`, `scripts-global`, `math-extended`.

- `@wasmoffice/fonts/node`: `localFontPack`, `systemFonts`, and `createNodeFontCache` (with `O_NOFOLLOW`, `realpath` confinement, and TOCTOU identity checks).
- `@wasmoffice/fonts/dsh`: `dshHostFonts` client adapter for owner-only `/wasmoffice-api/fonts/*` routes (`cache: "no-store"`, `redirect: "error"`).

## Design Principles

- **Offline by default**: No external requests occur unless a remote `FontSource` is explicitly configured.
- **No self-declared trust**: Sources provide `kind` and manifest bytes; the MoonBit core computes trust levels and permissions from trusted configuration and verified SHA-256 digests.
- **Bounded resources**: Streaming byte caps, configurable `Woff2Decoder` decompression bounds, and public-only persistent caching.

## License

Apache-2.0
