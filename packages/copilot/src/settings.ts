import {
  PROVIDER_PRESETS,
  redactSecrets,
  type ProviderId,
} from "@wasmoffice/agent-core";

export { PROVIDER_PRESETS, type ProviderId };

export type CopilotProviderKind = ProviderId;
export type CopilotToolMode = "compact" | "full";

export interface CopilotProviderSettings {
  readonly provider: CopilotProviderKind;
  readonly apiKey: string;
  readonly baseUrl: string;
  readonly model: string;
  readonly egressEnabled: boolean;
  readonly persistSettings: boolean;
  readonly persistApiKey?: boolean | undefined;
  readonly maxTurns: number;
  readonly toolMode: CopilotToolMode;
}

export interface CopilotSettingsSnapshot {
  readonly provider: CopilotProviderKind;
  readonly baseUrl: string;
  readonly model: string;
  readonly egressEnabled: boolean;
  readonly persistSettings: boolean;
  readonly persistApiKey: boolean;
  readonly maxTurns: number;
  readonly toolMode: CopilotToolMode;
  readonly apiKeyMasked: string;
  readonly apiKeyConfigured: boolean;
}

export const COPILOT_STORAGE_KEY = "wasmoffice.copilot.settings.v1";

export const DEFAULT_COPILOT_SETTINGS: CopilotProviderSettings = Object.freeze({
  provider: "deepseek",
  apiKey: "",
  baseUrl: PROVIDER_PRESETS.deepseek.baseUrl,
  model: PROVIDER_PRESETS.deepseek.defaultModel,
  egressEnabled: false,
  persistSettings: false,
  persistApiKey: false,
  maxTurns: 8,
  toolMode: "compact",
});

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem(key: string): void;
}

export interface CopilotSettingsStoreOptions {
  readonly storageKey?: string | undefined;
  readonly storage?: StorageLike | null | undefined;
  readonly initial?: Partial<CopilotProviderSettings> | undefined;
}

function defaultStorage(): StorageLike | null {
  try {
    if (typeof window === "undefined" || !("localStorage" in window)) {
      return null;
    }
    return window.localStorage;
  } catch {
    return null;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function normalizeProvider(raw: unknown): CopilotProviderKind | undefined {
  return raw === "deepseek" || raw === "openai" || raw === "custom"
    ? raw
    : undefined;
}

function normalizeToolMode(raw: unknown): CopilotToolMode | undefined {
  return raw === "compact" || raw === "full" ? raw : undefined;
}

function clampMaxTurns(value: number): number {
  if (!Number.isFinite(value)) return DEFAULT_COPILOT_SETTINGS.maxTurns;
  return Math.max(1, Math.min(32, Math.trunc(value)));
}

/** Masks an API key so the secret value is never exposed in UI snapshots or logs. */
export function maskApiKey(apiKey: string): string {
  const trimmed = apiKey.trim();
  if (trimmed.length === 0) return "";
  if (trimmed.length <= 6) return "••••";
  const prefix = trimmed.startsWith("sk-") ? "sk-" : "";
  const tail = trimmed.slice(-4);
  return `${prefix}...${tail}`;
}

/** Strips raw API keys, sk-* tokens, and Bearer tokens before surfacing error text. */
export function redactSecret(text: string, apiKey: string): string {
  return redactSecrets(text, apiKey.trim()).replaceAll(
    /\bsk-[A-Za-z0-9_-]{8,}\b/g,
    "sk-[redacted]",
  );
}

function mergeSettings(
  current: CopilotProviderSettings,
  patch: Partial<CopilotProviderSettings>,
): CopilotProviderSettings {
  const provider = patch.provider ?? current.provider;
  const providerChanged =
    patch.provider !== undefined && patch.provider !== current.provider;
  const preset = PROVIDER_PRESETS[provider];
  const baseUrl =
    patch.baseUrl !== undefined
      ? patch.baseUrl.trim()
      : providerChanged && provider !== "custom"
        ? preset.baseUrl
        : current.baseUrl;
  const model =
    patch.model !== undefined
      ? patch.model.trim()
      : providerChanged && provider !== "custom"
        ? preset.defaultModel
        : current.model;
  const persistSettings = patch.persistSettings ?? current.persistSettings;
  const persistApiKey =
    persistSettings && (patch.persistApiKey ?? current.persistApiKey ?? false);
  return Object.freeze({
    provider,
    apiKey: patch.apiKey !== undefined ? patch.apiKey.trim() : current.apiKey,
    baseUrl,
    model,
    egressEnabled: patch.egressEnabled ?? current.egressEnabled,
    persistSettings,
    persistApiKey,
    maxTurns:
      patch.maxTurns !== undefined
        ? clampMaxTurns(patch.maxTurns)
        : current.maxTurns,
    toolMode: patch.toolMode ?? current.toolMode,
  });
}

function parsePersistedSettings(raw: string): Partial<CopilotProviderSettings> {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!isRecord(parsed)) return {};
    const provider = normalizeProvider(parsed["provider"]);
    const toolMode = normalizeToolMode(parsed["toolMode"]);
    const patch: {
      provider?: CopilotProviderKind;
      baseUrl?: string;
      model?: string;
      egressEnabled?: boolean;
      persistSettings?: boolean;
      persistApiKey?: boolean;
      maxTurns?: number;
      toolMode?: CopilotToolMode;
      apiKey?: string;
    } = {};
    if (provider !== undefined) patch.provider = provider;
    if (typeof parsed["baseUrl"] === "string") {
      patch.baseUrl = parsed["baseUrl"];
    }
    if (typeof parsed["model"] === "string") patch.model = parsed["model"];
    if (typeof parsed["egressEnabled"] === "boolean") {
      patch.egressEnabled = parsed["egressEnabled"];
    }
    if (typeof parsed["persistSettings"] === "boolean") {
      patch.persistSettings = parsed["persistSettings"];
    }
    if (typeof parsed["persistApiKey"] === "boolean") {
      patch.persistApiKey = parsed["persistApiKey"];
    }
    if (typeof parsed["maxTurns"] === "number") {
      patch.maxTurns = parsed["maxTurns"];
    }
    if (toolMode !== undefined) patch.toolMode = toolMode;
    if (patch.persistApiKey === true && typeof parsed["apiKey"] === "string") {
      patch.apiKey = parsed["apiKey"];
    }
    return patch;
  } catch {
    return {};
  }
}

/**
 * Stores Copilot provider settings in memory by default. Writes to `localStorage`
 * only when `persistSettings` is explicitly enabled, and never persists `apiKey`
 * unless `persistApiKey` is also explicitly opted in.
 */
export class CopilotSettingsStore {
  private readonly storageKey: string;
  private readonly storage: StorageLike | null;
  private readonly listeners = new Set<() => void>();
  private current: CopilotProviderSettings;
  private cachedSnapshot: CopilotSettingsSnapshot;

  constructor(options: CopilotSettingsStoreOptions = {}) {
    this.storageKey = options.storageKey ?? COPILOT_STORAGE_KEY;
    this.storage =
      options.storage === undefined ? defaultStorage() : options.storage;
    const loaded = this.readPersisted();
    this.current = mergeSettings(
      mergeSettings(DEFAULT_COPILOT_SETTINGS, loaded),
      options.initial ?? {},
    );
    this.cachedSnapshot = this.buildSnapshot(this.current);
  }

  private buildSnapshot(
    settings: CopilotProviderSettings,
  ): CopilotSettingsSnapshot {
    const apiKeyConfigured = settings.apiKey.trim().length > 0;
    return Object.freeze({
      provider: settings.provider,
      baseUrl: settings.baseUrl,
      model: settings.model,
      egressEnabled: settings.egressEnabled,
      persistSettings: settings.persistSettings,
      persistApiKey: settings.persistApiKey === true,
      maxTurns: settings.maxTurns,
      toolMode: settings.toolMode,
      apiKeyMasked: maskApiKey(settings.apiKey),
      apiKeyConfigured,
    });
  }

  private readPersisted(): Partial<CopilotProviderSettings> {
    if (!this.storage) return {};
    try {
      const raw = this.storage.getItem(this.storageKey);
      return raw ? parsePersistedSettings(raw) : {};
    } catch {
      return {};
    }
  }

  private writePersisted(settings: CopilotProviderSettings): void {
    if (!this.storage) return;
    try {
      if (!settings.persistSettings) {
        this.storage.removeItem(this.storageKey);
        return;
      }
      const payload: Record<string, unknown> = {
        provider: settings.provider,
        baseUrl: settings.baseUrl,
        model: settings.model,
        egressEnabled: settings.egressEnabled,
        persistSettings: true,
        persistApiKey: settings.persistApiKey === true,
        maxTurns: settings.maxTurns,
        toolMode: settings.toolMode,
      };
      if (settings.persistApiKey === true && settings.apiKey.length > 0) {
        payload["apiKey"] = settings.apiKey;
      }
      this.storage.setItem(this.storageKey, JSON.stringify(payload));
    } catch {
      /* Ignore storage quota or privacy-mode errors cleanly. */
    }
  }

  private notify(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  /** Returns a safe masked snapshot suitable for UI rendering (`useSyncExternalStore`). */
  snapshot(): CopilotSettingsSnapshot {
    return this.cachedSnapshot;
  }

  /** Reads raw settings for internal transport construction only; never log or serialize. */
  getInternalSettings(): CopilotProviderSettings {
    return this.current;
  }

  update(patch: Partial<CopilotProviderSettings>): CopilotSettingsSnapshot {
    this.current = mergeSettings(this.current, patch);
    this.cachedSnapshot = this.buildSnapshot(this.current);
    this.writePersisted(this.current);
    this.notify();
    return this.cachedSnapshot;
  }

  reset(): CopilotSettingsSnapshot {
    this.current = DEFAULT_COPILOT_SETTINGS;
    this.cachedSnapshot = this.buildSnapshot(this.current);
    this.clearPersisted();
    this.notify();
    return this.cachedSnapshot;
  }

  clearPersisted(): void {
    if (!this.storage) return;
    try {
      this.storage.removeItem(this.storageKey);
    } catch {
      /* Ignore storage removal errors. */
    }
  }
}
