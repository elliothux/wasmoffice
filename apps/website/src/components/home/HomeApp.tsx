import type { Locale } from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";
import { BottomCtaSection } from "./BottomCtaSection";
import { FeaturesSection } from "./FeaturesSection";
import { FormatsBentoSection } from "./FormatsBentoSection";
import { HeroSection, type InstallSnippet } from "./HeroSection";
import { IntegrationSection } from "./IntegrationSection";
import { SiteFooter } from "./SiteFooter";
import { SiteHeader } from "./SiteHeader";

interface HomeHeaderAndHeroProps {
  locale: Locale;
  nav: HomeMessages["nav"];
  hero: HomeMessages["hero"];
  installSnippets: readonly InstallSnippet[];
}

interface HomeLowerSectionsProps {
  locale: Locale;
  integration: HomeMessages["integration"];
  formats: HomeMessages["formats"];
  features: HomeMessages["features"];
  cta: HomeMessages["cta"];
  footer: HomeMessages["footer"];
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

export function HomeLowerSections({
  locale,
  integration,
  formats,
  features,
  cta,
  footer,
}: HomeLowerSectionsProps) {
  return (
    <>
      <IntegrationSection messages={integration} />
      <FormatsBentoSection messages={formats} />
      <FeaturesSection messages={features} />
      <BottomCtaSection locale={locale} messages={cta} />
      <SiteFooter locale={locale} messages={footer} />
    </>
  );
}
