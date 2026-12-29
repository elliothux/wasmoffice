export const OFFICIAL_FONT_ORIGIN = "https://fonts.wasmoffice.dev";

export const OFFICIAL_FONT_PACK_VERSION = "1.0.0";

export const OFFICIAL_FONT_PACK_IDS = [
  "office-latin-metrics",
  "cjk-sc",
  "emoji-color",
  "cjk-tc",
  "cjk-jp",
  "cjk-kr",
  "scripts-global",
  "math-extended",
] as const;

export type OfficialFontPackId = (typeof OFFICIAL_FONT_PACK_IDS)[number];

/**
 * SHA-256 digests of the published `fonts.manifest.json` files served at
 * `https://fonts.wasmoffice.dev/1.0.0/<packId>/fonts.manifest.json`.
 */
export const OFFICIAL_FONT_PACK_DIGESTS: Readonly<
  Record<OfficialFontPackId, string>
> = {
  "office-latin-metrics":
    "1fc75fd9dfa56f31aadd19eaf46a40a71b4785162d54678a7bd3d100bff280fb",
  "cjk-sc": "93a8221c14e788bddfd0492ee33ac531b9b60548a00a26de2f5938863d4391d8",
  "emoji-color":
    "904b82a8013039d21f21c745ff3c0a02ff6894e2a4793ba0ddc151d94d8e26e8",
  "cjk-tc": "ffdd90285f0549239892d4119085970155ca0a3f1f4d640070f890ed7b34fd10",
  "cjk-jp": "022d494d6021258535019644b0194adf29c70a16260acc9effdb762d991a4fdc",
  "cjk-kr": "6eff601c4c77fa1c41d857cc9137d67f0c170268169eee2652181813b1c19c8b",
  "scripts-global":
    "2c1f945c814251872c4970418ba0d7cca77d880184ac63c1da86d655e83eb2d1",
  "math-extended":
    "1f8678b95fe5e14bee9ab2176466615166b0d17b39ea8d8c6f31634b4013c8b6",
};

function isOfficialFontPackId(packId: string): packId is OfficialFontPackId {
  return Object.hasOwn(OFFICIAL_FONT_PACK_DIGESTS, packId);
}

/**
 * Returns the built-in manifest SHA-256 trust anchor when `origin` and
 * `version` match the published official catalog.
 */
export function resolveBuiltinOfficialDigest(
  origin: string | URL | undefined,
  version: string | undefined,
  packId: string,
): string | undefined {
  if (
    origin === undefined ||
    version !== OFFICIAL_FONT_PACK_VERSION ||
    !isOfficialFontPackId(packId)
  ) {
    return undefined;
  }
  try {
    const parsed = origin instanceof URL ? origin : new URL(origin);
    if (
      parsed.origin !== OFFICIAL_FONT_ORIGIN ||
      (parsed.pathname !== "/" && parsed.pathname !== "")
    ) {
      return undefined;
    }
    return OFFICIAL_FONT_PACK_DIGESTS[packId];
  } catch {
    return undefined;
  }
}
