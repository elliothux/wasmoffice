import type { Locale } from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";
import { BottomCtaSection } from "./BottomCtaSection";
import { FeaturesSection } from "./FeaturesSection";
import { FormatsBentoSection } from "./FormatsBentoSection";
import { HeroSection } from "./HeroSection";
import { IntegrationSection } from "./IntegrationSection";
import { SiteFooter } from "./SiteFooter";
import { SiteHeader } from "./SiteHeader";

interface HomeAppProps {
  locale: Locale;
  messages: HomeMessages;
}

export function HomeHeaderAndHero({ locale, messages }: HomeAppProps) {
  return (
    <>
      <SiteHeader locale={locale} messages={messages.nav} activeRoute="home" />
      <HeroSection
        locale={locale}
        messages={messages.hero}
        snippets={messages.integration.snippets}
      />
    </>
  );
}

export function HomeLowerSections({ locale, messages }: HomeAppProps) {
  return (
    <>
      <IntegrationSection messages={messages.integration} />
      <FormatsBentoSection messages={messages.formats} />
      <FeaturesSection messages={messages.features} />
      <BottomCtaSection locale={locale} messages={messages.cta} />
      <SiteFooter locale={locale} messages={messages.footer} />
    </>
  );
}
