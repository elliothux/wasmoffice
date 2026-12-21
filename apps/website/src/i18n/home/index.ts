import type { Locale } from "../config";
import type { HomeMessages } from "../types";
import { enHomeMessages } from "./en";
import { esHomeMessages } from "./es";
import { jaHomeMessages } from "./ja";
import { koHomeMessages } from "./ko";
import { zhHomeMessages } from "./zh";

const homeMessagesByLocale: Record<Locale, HomeMessages> = {
  en: enHomeMessages,
  zh: zhHomeMessages,
  ja: jaHomeMessages,
  ko: koHomeMessages,
  es: esHomeMessages,
};

export function getHomeMessages(locale: Locale): HomeMessages {
  return homeMessagesByLocale[locale];
}
