export const WASMOFFICE_STYLE_ID = "dsh-wasmoffice";

export const wasmofficeClientCss = `
.wo-dsh-root {
  --wo-bg: var(--dsw-alias-bg-base, #ffffff);
  --wo-stage-bg: #f4f5f7;
  --wo-bar-bg: var(--dsw-alias-bg-layer-1, #ffffff);
  --wo-surface-subtle: var(--dsw-alias-interactive-bg-hover, rgba(38, 49, 72, 0.06));
  --wo-border: var(--dsw-alias-border-l2, rgba(0, 0, 0, 0.1));
  --wo-border-soft: var(--dsw-alias-border-l1, rgba(0, 0, 0, 0.05));
  --wo-fg: var(--dsw-alias-label-primary, #0f1115);
  --wo-fg-muted: var(--dsw-alias-label-secondary, #61666b);
  --wo-fg-faint: var(--dsw-alias-label-tertiary, #81858c);
  --wo-accent: #2563eb;
  --wo-editing: #d97706;
  --wo-error: var(--dsw-alias-state-error-primary, #dc2626);
  --wo-error-soft: rgba(220, 38, 38, 0.1);
  --wo-radius: var(--dsw-radius-sm, 8px);
  --wo-popover-shadow: 0 10px 28px rgba(15, 23, 42, 0.12), 0 0 0 1px var(--wo-border);

  display: flex;
  flex-direction: column;
  height: 100%;
  width: 100%;
  min-height: 0;
  min-width: 0;
  background: var(--wo-bg);
  color: var(--wo-fg);
  font-family: var(--dsw-font-family, -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", sans-serif);
  font-size: 12px;
  line-height: 1.4;
  position: relative;
  overflow: hidden;
  box-sizing: border-box;
}

body[data-ds-dark-theme] .wo-dsh-root {
  --wo-bg: var(--dsw-alias-bg-base, #17181b);
  --wo-stage-bg: #111214;
  --wo-bar-bg: var(--dsw-alias-bg-layer-1, #191a1e);
  --wo-surface-subtle: var(--dsw-alias-interactive-bg-hover, rgba(255, 255, 255, 0.08));
  --wo-border: var(--dsw-alias-border-l2, rgba(255, 255, 255, 0.1));
  --wo-border-soft: var(--dsw-alias-border-l1, rgba(255, 255, 255, 0.05));
  --wo-fg: var(--dsw-alias-label-primary, #eceef2);
  --wo-fg-muted: var(--dsw-alias-label-secondary, #a1a6b0);
  --wo-fg-faint: var(--dsw-alias-label-tertiary, #737882);
  --wo-accent: #60a5fa;
  --wo-editing: #fbbf24;
  --wo-error: #f87171;
  --wo-error-soft: rgba(248, 113, 113, 0.16);
  --wo-popover-shadow: 0 14px 36px rgba(0, 0, 0, 0.5), 0 0 0 1px var(--wo-border);
}

.wo-dsh-root *,
.wo-dsh-root *::before,
.wo-dsh-root *::after {
  box-sizing: border-box;
}

.wo-dsh-tab-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  max-width: 100%;
  min-width: 0;
}

.wo-dsh-tab-chip-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  line-height: 0;
}

.wo-dsh-tab-chip-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.wo-dsh-dot {
  width: 6px;
  height: 6px;
  border-radius: 999px;
  background: currentColor;
  flex-shrink: 0;
}

.wo-dsh-dot.is-pulsing {
  animation: wo-dsh-pulse 1.2s ease-in-out infinite;
}

@keyframes wo-dsh-pulse {
  0%, 100% { opacity: 1; transform: scale(1); }
  50% { opacity: 0.4; transform: scale(0.8); }
}

.wo-dsh-progress {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  height: 2px;
  background: var(--wo-border-soft);
  overflow: hidden;
  z-index: 15;
  pointer-events: none;
}

.wo-dsh-progress-bar {
  height: 100%;
  background: var(--wo-editing);
  transition: width 180ms ease;
}

.wo-dsh-stage {
  position: relative;
  flex: 1;
  min-height: 0;
  min-width: 0;
  display: flex;
  flex-direction: column;
  background: var(--wo-bg);
  overflow: hidden;
}

.wo-dsh-editor-wrap {
  flex: 1;
  min-height: 0;
  min-width: 0;
  height: 100%;
  width: 100%;
  display: flex;
  flex-direction: column;
}

.wo-dsh-editor-wrap > .wasmoffice-editor {
  flex: 1;
  min-height: 0;
  height: 100%;
  width: 100%;
}

.wo-dsh-activity-bar {
  position: absolute;
  left: 50%;
  bottom: 34px;
  transform: translateX(-50%);
  z-index: 10;
  display: inline-flex;
  align-items: center;
  gap: 8px;
  max-width: calc(100% - 24px);
  padding: 5px 10px;
  border-radius: 999px;
  border: 1px solid rgba(245, 158, 11, 0.35);
  background: rgba(255, 255, 255, 0.94);
  backdrop-filter: blur(8px);
  color: #b45309;
  font-size: 11px;
  font-weight: 500;
  box-shadow: 0 6px 18px rgba(15, 23, 42, 0.12);
}

.wo-dsh-activity-bar.is-done {
  border-color: rgba(16, 185, 129, 0.35);
  color: #047857;
}

.wo-dsh-activity-bar.is-warning {
  border-color: rgba(37, 99, 235, 0.35);
  color: #1d4ed8;
}

body[data-ds-dark-theme] .wo-dsh-activity-bar {
  background: rgba(25, 26, 30, 0.92);
  border-color: rgba(251, 191, 36, 0.4);
  color: #fde68a;
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.45);
}

body[data-ds-dark-theme] .wo-dsh-activity-bar.is-done {
  border-color: rgba(52, 211, 153, 0.4);
  color: #6ee7b7;
}

body[data-ds-dark-theme] .wo-dsh-activity-bar.is-warning {
  border-color: rgba(96, 165, 250, 0.45);
  color: #93c5fd;
}

.wo-dsh-activity-badge {
  font-size: 10px;
  font-weight: 700;
  text-transform: uppercase;
  letter-spacing: 0.04em;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(245, 158, 11, 0.16);
  flex-shrink: 0;
  opacity: 0.9;
}

.wo-dsh-activity-bar.is-done .wo-dsh-activity-badge {
  background: rgba(16, 185, 129, 0.16);
}

.wo-dsh-activity-bar.is-warning .wo-dsh-activity-badge {
  background: rgba(37, 99, 235, 0.14);
}

.wo-dsh-activity-label {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  min-width: 0;
}

.wo-dsh-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 22px;
  padding: 0 8px;
  border: 1px solid var(--wo-border);
  border-radius: 999px;
  background: var(--wo-bar-bg);
  color: var(--wo-fg);
  font-family: inherit;
  font-size: 11px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
  flex-shrink: 0;
}

.wo-dsh-btn:hover {
  background: var(--wo-surface-subtle);
}

.wo-dsh-overlay {
  position: absolute;
  inset: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: safe center;
  gap: 8px;
  padding: 32px;
  overflow-y: auto;
  text-align: center;
  color: var(--wo-fg-muted);
  background: var(--wo-stage-bg);
  z-index: 6;
}

.wo-dsh-empty-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 44px;
  height: 44px;
  border-radius: 12px;
  background: var(--wo-surface-subtle);
  color: var(--wo-fg-faint);
  margin-bottom: 4px;
}

.wo-dsh-empty-title {
  font-size: 13px;
  font-weight: 600;
  color: var(--wo-fg);
}

.wo-dsh-empty-hint {
  max-width: 280px;
  font-size: 12px;
  color: var(--wo-fg-faint);
  line-height: 1.5;
}

.wo-dsh-empty-actions {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-top: 6px;
}

.wo-dsh-error-card {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  width: min(360px, 100%);
  padding: 8px 4px;
  background: transparent;
  border: none;
  box-shadow: none;
  text-align: center;
  overflow-wrap: break-word;
  word-break: normal;
}

.wo-dsh-error-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 40px;
  height: 40px;
  border-radius: 12px;
  background: var(--wo-error-soft);
  color: var(--wo-error);
  flex-shrink: 0;
}

.wo-dsh-error-title {
  font-size: 14px;
  font-weight: 600;
  line-height: 1.35;
  letter-spacing: -0.01em;
  color: var(--wo-fg);
  overflow-wrap: break-word;
  word-break: normal;
}

.wo-dsh-error-file {
  max-width: 100%;
  padding: 3px 10px;
  border-radius: 6px;
  border: none;
  background: var(--wo-surface-subtle);
  color: var(--wo-fg-muted);
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
  font-size: 11.5px;
  line-height: 1.45;
  overflow-wrap: anywhere;
  word-break: normal;
}

.wo-dsh-error-hint {
  margin: 0;
  max-width: 300px;
  font-size: 12px;
  line-height: 1.55;
  color: var(--wo-fg-faint);
  overflow-wrap: break-word;
  word-break: normal;
}

.wo-dsh-error-actions {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
  gap: 8px;
  margin-top: 6px;
}

.wo-dsh-error-btn-primary {
  height: 30px;
  padding: 0 14px;
  border: none;
  border-radius: 8px;
  background: var(--wo-fg);
  color: var(--wo-bg);
  font-size: 12px;
  font-weight: 500;
}

.wo-dsh-error-btn-primary:hover {
  background: var(--wo-fg);
  opacity: 0.88;
}

.wo-dsh-error-btn-ghost {
  height: 30px;
  padding: 0 12px;
  border: none;
  border-radius: 8px;
  background: rgba(15, 23, 42, 0.07);
  color: var(--wo-fg);
  font-size: 12px;
  font-weight: 500;
}

.wo-dsh-error-btn-ghost:hover {
  background: rgba(15, 23, 42, 0.12);
  color: var(--wo-fg);
}

body[data-ds-dark-theme] .wo-dsh-error-btn-ghost {
  background: rgba(255, 255, 255, 0.1);
  color: var(--wo-fg);
}

body[data-ds-dark-theme] .wo-dsh-error-btn-ghost:hover {
  background: rgba(255, 255, 255, 0.16);
  color: var(--wo-fg);
}

.wo-dsh-error-details {
  width: 100%;
  margin-top: 4px;
  padding-top: 0;
  border-top: none;
  text-align: center;
}

.wo-dsh-error-details summary {
  cursor: pointer;
  user-select: none;
  font-size: 11px;
  font-weight: 500;
  color: var(--wo-fg-faint);
}

.wo-dsh-error-details summary:hover {
  color: var(--wo-fg-muted);
}

.wo-dsh-error-pre {
  margin: 8px 0 0;
  padding: 10px 12px;
  max-height: 160px;
  overflow: auto;
  border-radius: 8px;
  border: none;
  background: var(--wo-surface-subtle);
  color: var(--wo-fg-muted);
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
  font-size: 11px;
  line-height: 1.45;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  text-align: left;
}

.wo-dsh-spinner {
  width: 18px;
  height: 18px;
  border: 2px solid var(--wo-border);
  border-top-color: var(--wo-accent);
  border-radius: 999px;
  animation: wo-dsh-spin 700ms linear infinite;
}

@keyframes wo-dsh-spin {
  to { transform: rotate(360deg); }
}

.wo-dsh-timeline {
  position: absolute;
  top: 46px;
  right: 8px;
  width: min(320px, calc(100% - 16px));
  max-height: min(320px, calc(100% - 88px));
  overflow-y: auto;
  padding: 8px 10px;
  border-radius: 10px;
  background: var(--wo-bar-bg);
  box-shadow: var(--wo-popover-shadow);
  z-index: 14;
}

.wo-dsh-tl-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding-bottom: 6px;
  margin-bottom: 4px;
  border-bottom: 1px solid var(--wo-border-soft);
  font-size: 11px;
  font-weight: 600;
  color: var(--wo-fg);
}

.wo-dsh-tl-count {
  font-size: 10px;
  font-variant-numeric: tabular-nums;
  color: var(--wo-fg-faint);
}

.wo-dsh-tl-empty {
  padding: 14px 6px;
  text-align: center;
  font-size: 11px;
  color: var(--wo-fg-faint);
}

.wo-dsh-tl-item {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 5px 2px;
  font-size: 11px;
  border-bottom: 1px solid var(--wo-border-soft);
}

.wo-dsh-tl-item:last-child {
  border-bottom: none;
}

.wo-dsh-tl-body {
  flex: 1;
  min-width: 0;
}

.wo-dsh-tl-label {
  color: var(--wo-fg);
  font-weight: 500;
}

.wo-dsh-tl-summary {
  color: var(--wo-fg-muted);
  word-break: break-word;
  margin-top: 1px;
}

.wo-dsh-tl-time {
  font-size: 10px;
  font-variant-numeric: tabular-nums;
  color: var(--wo-fg-faint);
  flex-shrink: 0;
}
`;

export function injectWasmOfficeStyles(): () => void {
  if (typeof document === "undefined") return () => {};
  const selector = `style[data-plugin-css=${JSON.stringify(WASMOFFICE_STYLE_ID)}]`;
  if (document.querySelector(selector) !== null) {
    return () => {};
  }
  const style = document.createElement("style");
  style.dataset.plugin = "@wasmoffice/dsh-wasmoffice";
  style.dataset.pluginCss = WASMOFFICE_STYLE_ID;
  style.textContent = wasmofficeClientCss;
  document.head.appendChild(style);
  return () => {
    style.remove();
  };
}
