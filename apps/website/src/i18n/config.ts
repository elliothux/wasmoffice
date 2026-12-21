import {
  defaultLocale,
  detectAcceptLanguage,
  isLocale,
  LOCALE_COOKIE_NAME,
  matchLocaleTag,
  parseLocaleCookie,
  supportedLocales,
  type Locale,
} from "./negotiate";

export {
  defaultLocale,
  detectAcceptLanguage,
  isLocale,
  LOCALE_COOKIE_NAME,
  parseLocaleCookie,
  supportedLocales,
  type Locale,
};

export const activeLocales: readonly Locale[] = ["en", "zh", "ja", "ko", "es"];

export const docsLocales = ["en", "zh"] as const;
export type DocsLocale = (typeof docsLocales)[number];

export const LOCALE_STORAGE_KEY = "wasmoffice:locale";

export const localeConfig = {
  en: { htmlLang: "en", label: "English", path: "en" },
  zh: { htmlLang: "zh-CN", label: "简体中文", path: "zh" },
  ja: { htmlLang: "ja", label: "日本語", path: "ja" },
  ko: { htmlLang: "ko", label: "한국어", path: "ko" },
  es: { htmlLang: "es", label: "Español", path: "es" },
} as const satisfies Record<
  Locale,
  { htmlLang: string; label: string; path: string }
>;

export function editorLocaleFor(locale: Locale): "en-US" | "zh-CN" {
  return locale === "zh" ? "zh-CN" : "en-US";
}

export function docsLocaleFor(locale: Locale): DocsLocale {
  return locale === "zh" ? "zh" : "en";
}

export function detectSystemLocale(languages?: readonly string[]): Locale {
  const candidates =
    languages && languages.length > 0
      ? languages
      : typeof navigator !== "undefined"
        ? navigator.languages && navigator.languages.length > 0
          ? navigator.languages
          : navigator.language
            ? [navigator.language]
            : []
        : [];

  for (const raw of candidates) {
    const matched = matchLocaleTag(raw);
    if (matched) return matched;
  }
  return defaultLocale;
}

export function getStoredLocale(): Locale | null {
  try {
    if (typeof document !== "undefined") {
      const fromCookie = parseLocaleCookie(document.cookie);
      if (fromCookie) return fromCookie;
    }
  } catch {
    // Ignore cookie read errors
  }
  try {
    if (
      typeof window === "undefined" ||
      typeof window.localStorage === "undefined"
    ) {
      return null;
    }
    const stored = window.localStorage.getItem(LOCALE_STORAGE_KEY);
    return isLocale(stored) ? stored : null;
  } catch {
    return null;
  }
}

export function persistLocale(locale: Locale): void {
  try {
    if (typeof document !== "undefined") {
      const secure =
        typeof location !== "undefined" && location.protocol === "https:"
          ? "; Secure"
          : "";
      document.cookie = `${LOCALE_COOKIE_NAME}=${encodeURIComponent(locale)}; Path=/; Max-Age=31536000; SameSite=Lax${secure}`;
    }
  } catch {
    // Ignore cookie write errors
  }
  try {
    if (
      typeof window !== "undefined" &&
      typeof window.localStorage !== "undefined"
    ) {
      window.localStorage.setItem(LOCALE_STORAGE_KEY, locale);
    }
  } catch {
    // Ignore storage quota or privacy mode errors
  }
}

export function localeFromPath(pathname: string): Locale {
  for (const loc of supportedLocales) {
    if (pathname === `/${loc}` || pathname.startsWith(`/${loc}/`)) {
      return loc;
    }
  }
  return defaultLocale;
}

export function localePath(locale: Locale, pathname = "/"): string {
  const normalized = pathname.startsWith("/") ? pathname : `/${pathname}`;
  const stripped =
    normalized.replace(/^\/(?:en|zh|ja|ko|es)(?=\/|$)/, "") || "/";
  const prefix = localeConfig[locale].path;
  return stripped === "/" ? `/${prefix}/` : `/${prefix}${stripped}`;
}

export function homeHref(locale: Locale = defaultLocale): string {
  return localePath(locale, "/");
}

export function docsHref(locale: Locale = defaultLocale, route = ""): string {
  const clean = route.replace(/^\/+|\/+$/g, "");
  return localePath(docsLocaleFor(locale), clean ? `/docs/${clean}/` : "/docs/");
}

export function examplesHref(
  locale: Locale = defaultLocale,
  route = "",
): string {
  const clean = route.replace(/^\/+|\/+$/g, "");
  return localePath(locale, clean ? `/examples/${clean}/` : "/examples/");
}

export function playgroundHref(
  locale: Locale = defaultLocale,
  category: string,
  slug: string,
): string {
  return localePath(locale, `/playground/${category}/${slug}/`);
}
