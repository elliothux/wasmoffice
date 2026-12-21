import type { Locale } from "../config";
import { enExampleBundle } from "./en";
import { esExampleBundle } from "./es";
import { jaExampleBundle } from "./ja";
import { koExampleBundle } from "./ko";
import type { ExampleLocaleBundle } from "./types";
import { zhExampleBundle } from "./zh";

const bundles: Record<Locale, ExampleLocaleBundle> = {
  en: enExampleBundle,
  zh: zhExampleBundle,
  ja: jaExampleBundle,
  ko: koExampleBundle,
  es: esExampleBundle,
};

export function getExampleLocaleBundle(locale: Locale): ExampleLocaleBundle {
  return bundles[locale];
}
