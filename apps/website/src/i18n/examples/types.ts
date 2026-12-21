export interface LocalizedCategoryCopy {
  readonly label: string;
  readonly description: string;
}

export interface LocalizedCaseCopy {
  readonly title: string;
  readonly summary: string;
  readonly badge?: string;
  readonly tags: readonly string[];
  readonly metrics: string;
  readonly whatToTry: readonly string[];
}

export interface ExampleLocaleBundle {
  readonly categories: Readonly<Record<string, LocalizedCategoryCopy>>;
  readonly cases: Readonly<Record<string, LocalizedCaseCopy>>;
}
