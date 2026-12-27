export type FormatId = "docx" | "xlsx" | "pptx" | "pdf";

export type FeatureIconId =
  | "layout"
  | "headless"
  | "components"
  | "formula"
  | "streaming"
  | "plugins"
  | "ai"
  | "collab"
  | "formats"
  | "diff"
  | "security"
  | "providers";

export interface FeatureCardItem {
  id: FeatureIconId;
  title: string;
  description: string;
  accentColor: string;
  wip?: boolean;
}

export interface FormatCardCopy {
  id: FormatId;
  ext: string;
  name: string;
  accentColor: string;
  tagline: string;
  examplePath: string;
  docsPath: string;
}

export interface IntegrationHighlight {
  title: string;
  description: string;
}

export type IntegrationRuntimeId =
  | "react"
  | "vue"
  | "svelte"
  | "solid"
  | "web"
  | "node"
  | "moonbit"
  | "python"
  | "rust"
  | "go"
  | "swift"
  | "java"
  | "csharp"
  | "dart"
  | "ruby"
  | "elixir"
  | "homebrew"
  | "scoop"
  | "winget"
  | "deb"
  | "rpm"
  | "cargo"
  | "releases";

export interface IntegrationSnippet {
  id: IntegrationRuntimeId;
  label: string;
  installCmd: string;
  installPrefix?: string;
  language: string;
  code: string;
}

export interface HomeMessages {
  metadata: {
    title: string;
    description: string;
  };
  nav: {
    ariaLabel: string;
    examples: string;
    docs: string;
    github: string;
    languageLabel: string;
    currentLocale: string;
    locales: readonly { code: string; label: string; active?: boolean }[];
    menuOpen: string;
    menuClose: string;
  };
  hero: {
    title: string;
    subtitle: string;
    primaryCta: string;
    installCmd: string;
    installTablistLabel: string;
    copiedLabel: string;
  };
  demo: {
    openLocalFile: string;
    editMode: string;
    viewMode: string;
    fullscreen: string;
    tabs: readonly {
      id: FormatId;
      label: string;
      sampleUrl: string;
      sampleName: string;
      playgroundHref: string;
      accent: string;
    }[];
  };
  integration: {
    heading: string;
    subheading: string;
    highlights: readonly IntegrationHighlight[];
    tablistLabel: string;
    copyInstallTitle: string;
    copyLabel: string;
    copiedLabel: string;
    snippets: readonly IntegrationSnippet[];
  };
  formats: {
    heading: string;
    isoLabelSuffix: string;
    items: readonly FormatCardCopy[];
  };
  features: {
    heading: string;
    subheading: string;
    items: readonly FeatureCardItem[];
  };
  cta: {
    heading: string;
    subheading: string;
    primaryLabel: string;
    secondaryLabel: string;
  };
  footer: {
    tagline: string;
    columns: readonly {
      title: string;
      links: readonly { label: string; href: string }[];
    }[];
    copyright: string;
  };
}
