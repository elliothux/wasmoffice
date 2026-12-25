import type { Locale } from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";
import { HeroSection, type InstallSnippet } from "./HeroSection";
import { SiteHeader } from "./SiteHeader";

interface HomeHeaderAndHeroProps {
  locale: Locale;
  nav: HomeMessages["nav"];
  hero: HomeMessages["hero"];
  installSnippets: readonly InstallSnippet[];
}

export function HomeHeaderAndHero({
  locale,
  nav,
  hero,
  installSnippets,
}: HomeHeaderAndHeroProps) {
  return (
    <>
      <SiteHeader locale={locale} messages={nav} activeRoute="home" />
      <HeroSection locale={locale} messages={hero} snippets={installSnippets} />
    </>
  );
}
