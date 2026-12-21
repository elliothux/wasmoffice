export const supportedLocales = ["en", "zh", "ja", "ko", "es"] as const;
export type Locale = (typeof supportedLocales)[number];

export const defaultLocale: Locale = "en";
export const LOCALE_COOKIE_NAME = "wasmoffice_locale";

export function isLocale(value: string | null | undefined): value is Locale {
  if (!value) return false;
  return (supportedLocales as readonly string[]).includes(value);
}

export function matchLocaleTag(raw: string): Locale | null {
  const tag = raw.trim().toLowerCase();
  if (!tag) return null;
  if (tag.startsWith("zh")) return "zh";
  if (tag.startsWith("ja")) return "ja";
  if (tag.startsWith("ko")) return "ko";
  if (tag.startsWith("es")) return "es";
  if (tag.startsWith("en")) return "en";
  return null;
}

export function parseLocaleCookie(
  cookieHeader: string | null | undefined,
): Locale | null {
  if (!cookieHeader) return null;
  const segments = cookieHeader.split(";");
  for (const segment of segments) {
    const eqIdx = segment.indexOf("=");
    if (eqIdx === -1) continue;
    const key = segment.slice(0, eqIdx).trim();
    if (key !== LOCALE_COOKIE_NAME) continue;
    const rawValue = segment.slice(eqIdx + 1).trim();
    let decoded = rawValue;
    try {
      decoded = decodeURIComponent(rawValue);
    } catch {
      // Keep raw value if percent-decoding fails
    }
    return isLocale(decoded) ? decoded : null;
  }
  return null;
}

export function detectAcceptLanguage(
  header: string | null | undefined,
): Locale {
  if (!header) return defaultLocale;
  const entries = header
    .split(",")
    .map((part, index) => {
      const [rawTag = "", ...params] = part.split(";");
      let q = 1;
      for (const param of params) {
        const trimmed = param.trim().toLowerCase();
        if (trimmed.startsWith("q=")) {
          const parsed = Number.parseFloat(trimmed.slice(2));
          if (Number.isFinite(parsed)) {
            q = Math.max(0, Math.min(1, parsed));
          } else {
            q = 0;
          }
        }
      }
      return { tag: rawTag.trim(), q, index };
    })
    .filter((entry) => entry.tag.length > 0 && entry.q > 0)
    .sort((a, b) => (b.q !== a.q ? b.q - a.q : a.index - b.index));

  for (const entry of entries) {
    const matched = matchLocaleTag(entry.tag);
    if (matched) return matched;
  }
  return defaultLocale;
}
