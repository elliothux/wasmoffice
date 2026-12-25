import { useState } from "react";
import type { MemoryEntry } from "@wasmoffice/agent-core";
import {
  PROVIDER_PRESETS,
  type CopilotProviderKind,
  type CopilotProviderSettings,
  type CopilotSettingsSnapshot,
  type CopilotToolMode,
} from "./settings.js";
import {
  dangerButtonStyle,
  drawerStyle,
  fieldLabelStyle,
  iconBtnStyle,
  inputStyle,
  palette,
} from "./styles.js";

export interface CopilotSettingsDrawerProps {
  readonly settings: CopilotSettingsSnapshot;
  readonly onUpdate: (patch: Partial<CopilotProviderSettings>) => void;
  readonly onReset: () => void;
  readonly onClearPersisted: () => void;
}

export function CopilotSettingsDrawer({
  settings,
  onUpdate,
  onReset,
  onClearPersisted,
}: CopilotSettingsDrawerProps) {
  const [apiKeyDraft, setApiKeyDraft] = useState("");
  const preset = PROVIDER_PRESETS[settings.provider];

  const handleApplyKey = () => {
    const trimmed = apiKeyDraft.trim();
    if (!trimmed) return;
    onUpdate({ apiKey: trimmed });
    setApiKeyDraft("");
  };

  const handleClearKey = () => {
    setApiKeyDraft("");
    onUpdate({ apiKey: "" });
  };

  return (
    <div data-copilot-settings="true" style={drawerStyle}>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
        }}
      >
        <strong style={{ fontSize: "12px" }}>Provider Settings</strong>
        <span
          data-copilot-egress-badge={settings.egressEnabled ? "on" : "off"}
          style={{
            fontSize: "10px",
            padding: "1px 6px",
            borderRadius: "999px",
            border: `1px solid ${
              settings.egressEnabled ? palette.warnBorder : palette.borderStrong
            }`,
            background: settings.egressEnabled
              ? palette.warnSoft
              : palette.surfaceSubtle,
            color: settings.egressEnabled ? palette.warn : palette.inkMuted,
          }}
        >
          {settings.egressEnabled ? "Egress ON" : "Offline"}
        </span>
      </div>

      <label style={fieldLabelStyle}>
        Provider
        <select
          data-copilot-input="provider"
          value={settings.provider}
          onChange={(e) => {
            const value = e.target.value;
            if (
              value === "deepseek" ||
              value === "openai" ||
              value === "custom"
            ) {
              const next: CopilotProviderKind = value;
              onUpdate({ provider: next });
            }
          }}
          style={inputStyle}
        >
          <option value="deepseek">DeepSeek</option>
          <option value="openai">OpenAI</option>
          <option value="custom">Custom (OpenAI-compatible)</option>
        </select>
      </label>

      <label style={fieldLabelStyle}>
        Base URL
        <input
          data-copilot-input="base-url"
          type="url"
          value={settings.baseUrl}
          placeholder="https://api.deepseek.com/v1"
          onChange={(e) => onUpdate({ baseUrl: e.target.value })}
          style={inputStyle}
        />
      </label>

      <label style={fieldLabelStyle}>
        Model
        <input
          data-copilot-input="model"
          type="text"
          list="wo-copilot-model-list"
          value={settings.model}
          placeholder="deepseek-flash"
          onChange={(e) => onUpdate({ model: e.target.value })}
          style={inputStyle}
        />
        <datalist id="wo-copilot-model-list">
          {preset.models.map((model) => (
            <option key={model} value={model} />
          ))}
        </datalist>
      </label>

      <div style={fieldLabelStyle}>
        <label htmlFor="wo-copilot-api-key">API Key</label>
        <div style={{ display: "flex", gap: "4px" }}>
          <input
            id="wo-copilot-api-key"
            data-copilot-input="api-key"
            type="password"
            autoComplete="off"
            value={apiKeyDraft}
            placeholder={
              settings.apiKeyConfigured
                ? `Configured (${settings.apiKeyMasked})`
                : "Enter API key..."
            }
            onChange={(e) => setApiKeyDraft(e.target.value)}
            onKeyDown={(e) => {
              if (
                e.key === "Enter" &&
                !e.nativeEvent.isComposing &&
                e.keyCode !== 229
              ) {
                e.preventDefault();
                handleApplyKey();
              }
            }}
            style={{ ...inputStyle, flex: 1 }}
          />
          <button
            type="button"
            data-copilot-action="save-api-key"
            disabled={!apiKeyDraft.trim()}
            onClick={handleApplyKey}
            style={iconBtnStyle}
          >
            Set
          </button>
          {settings.apiKeyConfigured && (
            <button
              type="button"
              data-copilot-action="clear-api-key"
              onClick={handleClearKey}
              style={iconBtnStyle}
            >
              Clear
            </button>
          )}
        </div>
        <span
          data-copilot-api-key-status={
            settings.apiKeyConfigured ? "configured" : "missing"
          }
          style={{ fontSize: "10px", color: palette.inkSubtle }}
        >
          {settings.apiKeyConfigured
            ? `Stored (${settings.apiKeyMasked})`
            : "Not configured (stays in memory by default)"}
        </span>
      </div>

      <label
        style={{
          display: "flex",
          alignItems: "center",
          gap: "6px",
          fontSize: "11px",
          color: palette.ink,
          cursor: "pointer",
        }}
      >
        <input
          data-copilot-input="egress-enabled"
          type="checkbox"
          checked={settings.egressEnabled}
          onChange={(e) => onUpdate({ egressEnabled: e.target.checked })}
        />
        Enable external model requests
      </label>

      <label
        style={{
          display: "flex",
          alignItems: "center",
          gap: "6px",
          fontSize: "11px",
          color: palette.ink,
          cursor: "pointer",
        }}
      >
        <input
          data-copilot-input="persist-settings"
          type="checkbox"
          checked={settings.persistSettings}
          onChange={(e) => onUpdate({ persistSettings: e.target.checked })}
        />
        Persist settings in localStorage
      </label>

      {settings.persistSettings && (
        <label
          style={{
            display: "flex",
            alignItems: "center",
            gap: "6px",
            fontSize: "11px",
            paddingLeft: "18px",
            color: palette.warn,
            cursor: "pointer",
          }}
        >
          <input
            data-copilot-input="persist-api-key"
            type="checkbox"
            checked={settings.persistApiKey}
            onChange={(e) => onUpdate({ persistApiKey: e.target.checked })}
          />
          Also persist API key (opt-in)
        </label>
      )}

      <div style={{ display: "flex", gap: "8px" }}>
        <label style={{ ...fieldLabelStyle, flex: 1 }}>
          Tool mode
          <select
            data-copilot-input="tool-mode"
            value={settings.toolMode}
            onChange={(e) => {
              const value = e.target.value;
              if (value === "compact" || value === "full") {
                const mode: CopilotToolMode = value;
                onUpdate({ toolMode: mode });
              }
            }}
            style={inputStyle}
          >
            <option value="compact">compact</option>
            <option value="full">full</option>
          </select>
        </label>

        <label style={{ ...fieldLabelStyle, width: "76px" }}>
          Max turns
          <input
            data-copilot-input="max-turns"
            type="number"
            min={1}
            max={32}
            value={settings.maxTurns}
            onChange={(e) => {
              const parsed = Number(e.target.value);
              if (Number.isFinite(parsed)) {
                onUpdate({ maxTurns: parsed });
              }
            }}
            style={inputStyle}
          />
        </label>
      </div>

      <div style={{ display: "flex", gap: "6px", justifyContent: "flex-end" }}>
        <button
          type="button"
          data-copilot-action="clear-persisted"
          onClick={onClearPersisted}
          style={iconBtnStyle}
        >
          Clear saved
        </button>
        <button
          type="button"
          data-copilot-action="reset-settings"
          onClick={() => {
            setApiKeyDraft("");
            onReset();
          }}
          style={dangerButtonStyle}
        >
          Reset
        </button>
      </div>
    </div>
  );
}

export interface CopilotMemoryDrawerProps {
  readonly entries: readonly MemoryEntry[];
  readonly onRevoke: (id: string) => void;
  readonly onClearAll: () => void;
}

export function CopilotMemoryDrawer({
  entries,
  onRevoke,
  onClearAll,
}: CopilotMemoryDrawerProps) {
  return (
    <div data-copilot-memory="true" style={drawerStyle}>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
        }}
      >
        <strong style={{ fontSize: "12px" }}>Memory ({entries.length})</strong>
        {entries.length > 0 && (
          <button
            type="button"
            data-copilot-action="clear-memory"
            onClick={onClearAll}
            style={dangerButtonStyle}
          >
            Clear all
          </button>
        )}
      </div>

      {entries.length === 0 ? (
        <div style={{ fontSize: "11px", color: palette.inkSubtle }}>
          No stored memory entries for this session.
        </div>
      ) : (
        <div style={{ display: "flex", flexDirection: "column", gap: "6px" }}>
          {entries.map((entry) => (
            <div
              key={entry.id}
              data-copilot-memory-item={entry.id}
              style={{
                padding: "6px 8px",
                borderRadius: "6px",
                border: `1px solid ${palette.border}`,
                background: palette.surface,
                display: "flex",
                justifyContent: "space-between",
                alignItems: "flex-start",
                gap: "8px",
              }}
            >
              <div style={{ minWidth: 0, flex: 1 }}>
                <div style={{ fontWeight: 600, fontSize: "11px" }}>
                  {entry.key}
                </div>
                <div
                  style={{
                    fontSize: "11px",
                    color: palette.inkMuted,
                    wordBreak: "break-word",
                  }}
                >
                  {entry.value}
                </div>
                {entry.source && (
                  <div style={{ fontSize: "10px", color: palette.inkSubtle }}>
                    {entry.source}
                  </div>
                )}
              </div>
              <button
                type="button"
                data-copilot-action="revoke-memory"
                onClick={() => onRevoke(entry.id)}
                style={iconBtnStyle}
              >
                Revoke
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
