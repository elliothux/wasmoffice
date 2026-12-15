export const showStyles = `
  :host {
    position: absolute;
    inset: 0;
    display: block;
    overflow: hidden;
    outline: none;
    container-type: size;
    color: #eef0f5;
    background: #08090b;
    font: 14px/1.45 system-ui, sans-serif;
    color-scheme: dark;
    --show-surface: #1b1e25;
    --show-border: #373c48;
    --show-muted: #aeb8c9;
    --show-accent: #bbd0ff;
    --show-edge: clamp(8px, 1.8cqh, 20px);
  }
  *, *::before, *::after { box-sizing: border-box; }
  [hidden] { display: none !important; }
  h2, p, pre, ul { margin: 0; }
  h2 { font-size: 13px; font-weight: 650; }
  button, input, a {
    border: 1px solid transparent;
    border-radius: 8px;
    min-height: 44px;
    padding: 6px 10px;
    font: inherit;
    color: inherit;
    background: transparent;
  }
  button, input, a[href] { cursor: pointer; }
  button:hover, a:hover { background: #2e3440; }
  button[aria-pressed="true"], button[aria-expanded="true"] { color: #d7e4ff; background: #2c4168; }
  button:disabled { opacity: .48; cursor: default; }
  :focus-visible { outline: 2px solid #a6c4ff; outline-offset: -2px; }
  button svg { width: 18px; height: 18px; flex: none; }
  .show-header, .show-sidebar, .show-current .show-slide-caption { display: none; }
  .show-workspace, .show-current, .slide-fit { position: absolute; inset: 0; }
  .slide-fit {
    display: grid;
    place-items: center;
    min-width: 0;
    min-height: 0;
    overflow: hidden;
    background: #08090b;
  }
  .slide-fit > canvas { max-width: 100%; max-height: 100%; }
  :host([data-blank]) .show-workspace { visibility: hidden; }
  :host([data-blank]) { background: #000; }
  .show-rail {
    position: absolute;
    z-index: 1;
    inset: auto 0 var(--show-edge);
    width: max-content;
    max-width: calc(100% - 8px);
    margin-inline: auto;
    opacity: 0;
    pointer-events: none;
    transition: opacity 140ms ease;
  }
  :host([data-controls]) .show-rail, .show-rail:has(:focus-visible) {
    opacity: 1;
    pointer-events: auto;
  }
  .show-toolbar, .show-control-group {
    display: flex;
    align-items: center;
    gap: 2px;
  }
  .show-toolbar {
    gap: 7px;
    padding: 5px;
    border: 1px solid var(--show-border);
    border-radius: 14px;
    background: #171a20;
    box-shadow: 0 8px 26px #0008;
  }
  .show-control-group + .show-control-group {
    border-inline-start: 1px solid var(--show-border);
    padding-inline-start: 7px;
  }
  .show-toolbar button, .show-return, .show-panel-actions button {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 7px;
  }
  .show-toolbar button {
    position: relative;
    min-width: 44px;
    white-space: nowrap;
  }
  .show-icon-button { padding-inline: 8px; }
  .show-counter {
    padding-inline: 9px;
    font-weight: 650;
    font-variant-numeric: tabular-nums;
  }
  .show-counter svg { width: 12px; height: 12px; color: var(--show-muted); }
  .show-toolbar .show-end {
    margin-inline-start: 3px;
    padding-inline: 11px;
    color: #ffe3e5;
    background: #522b34;
    border-color: #78424e;
    font-weight: 650;
  }
  .show-toolbar .show-end:hover { background: #783846; }
  .show-toolbar [data-tip]:is(:focus-visible, :hover)::after {
    position: absolute;
    inset: auto auto calc(100% + 10px) 50%;
    translate: -50%;
    z-index: 2;
    min-width: max-content;
    padding: 5px 8px;
    border: 1px solid var(--show-border);
    border-radius: 6px;
    color: #eef0f5;
    background: #171a20;
    content: attr(data-tip);
    font-size: 12px;
    font-weight: 500;
    pointer-events: none;
  }
  .show-rail:has(.show-panel:not([hidden])) [data-tip]::after { display: none; }
  .show-panel {
    position: absolute;
    inset-block-end: calc(100% + 8px);
    display: grid;
    align-content: start;
    gap: 10px;
    width: min(348px, calc(100cqw - 16px));
    max-height: min(60cqh, 456px);
    padding: 10px;
    overflow: auto;
    overscroll-behavior: contain;
    scrollbar-gutter: stable;
    border: 1px solid var(--show-border);
    border-radius: 12px;
    background: var(--show-surface);
    box-shadow: 0 12px 30px #0009;
  }
  .show-jump { inset-inline-start: 50%; translate: -50%; }
  .show-more { inset-inline-end: 0; }
  .show-panel-header, .show-endpoints, .show-ink-controls, .show-media > section > div {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 4px;
  }
  .show-panel-header { justify-content: space-between; gap: 4px 8px; padding: 0 3px; }
  .show-panel-actions, .show-panel-section, .show-links, .show-media > section { display: grid; gap: 3px; }
  .show-panel-actions button, .show-links > :is(button, a) {
    justify-content: flex-start;
    text-align: start;
    overflow-wrap: anywhere;
  }
  .show-panel-section, .show-media {
    border-block-start: 1px solid var(--show-border);
    padding-block-start: 8px;
  }
  .show-panel-section h2, .show-media h2 { padding-inline: 6px; color: var(--show-muted); }
  .show-panel select { min-height: 44px; max-width: 100%; padding: 6px; border-radius: 8px; font: inherit; }
  .show-display-status { padding-inline: 6px; color: var(--show-muted); }
  .show-display-status:empty { display: none; }
  .show-ink-controls label { display: inline-flex; align-items: center; gap: 7px; padding-inline: 6px; }
  .show-ink-controls input[type="color"] { width: 44px; padding: 6px; }
  .show-ink-controls button, .show-endpoints button, .show-media button { border-color: var(--show-border); }
  .show-media > section > div { column-gap: 6px; padding: 4px; overflow-wrap: anywhere; min-width: 0; }
  .show-media > section > div > :is(span, p) { flex-basis: 100%; }
  .show-media p { color: #ffcf95; }
  .show-media p:empty, .show-media:has(> section[hidden]), .show-link-section:has(.show-links:empty) {
    display: none;
  }
  .show-slide-list { display: grid; gap: 2px; padding: 0; list-style: none; }
  .show-slide-list button {
    display: grid;
    grid-template-columns: minmax(2ch, max-content) minmax(0, 1fr);
    align-items: center;
    gap: 12px;
    width: 100%;
    text-align: start;
  }
  .show-slide-list button > :first-child { color: var(--show-muted); font-variant-numeric: tabular-nums; }
  .show-slide-list button > :last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .show-slide-list button[aria-current="true"] { background: #2c4168; }
  .show-notices {
    position: absolute;
    inset: auto 0 calc(var(--show-edge) + 66px);
    display: grid;
    justify-items: center;
    gap: 4px;
    padding-inline: 8px;
    pointer-events: none;
  }
  :host(:has(.show-panel:not([hidden]))) .show-notices {
    inset: var(--show-edge) 0 auto;
  }
  .show-feedback {
    width: fit-content;
    max-width: min(500px, 100%);
    padding: 7px 12px;
    border: 1px solid #595043;
    border-radius: 8px;
    color: #ffe1b9;
    background: #29231d;
    text-align: center;
    overflow-wrap: anywhere;
  }
  .show-reading, .show-feedback:empty,
  :host(:not([data-notices])) .show-feedback {
    position: absolute;
    width: 1px;
    height: 1px;
    padding: 0;
    border: 0;
    overflow: hidden;
    clip-path: inset(50%);
  }
  :host([data-rehearsing]) .show-header,
  :host([data-presenter]) .show-header {
    display: flex;
    align-items: center;
    gap: 16px;
    min-width: 0;
  }
  :host([data-rehearsing]:not([data-presenter])) .show-header {
    position: absolute;
    z-index: 1;
    top: var(--show-edge);
    inset-inline: var(--show-edge);
    justify-content: flex-end;
    pointer-events: none;
  }
  .show-presenter-identity { flex: 1; min-width: 0; }
  .show-presenter-identity h2 { font-size: clamp(17px, 2cqw, 24px); }
  .show-presenter-hint { color: var(--show-muted); font-size: 13px; margin-block-start: 3px; }
  .show-clock { display: grid; gap: 2px; color: var(--show-muted); text-align: end; white-space: nowrap; }
  .show-clock-value {
    color: #f0f3fa;
    font-size: clamp(28px, 4.1cqw, 52px);
    font-weight: 650;
    font-variant-numeric: tabular-nums;
    line-height: 1;
  }
  :host([data-rehearsing]:not([data-presenter])) .show-clock {
    padding: 7px 12px;
    border: 1px solid var(--show-border);
    border-radius: 10px;
    background: var(--show-surface);
  }
  .show-return {
    flex: none;
    margin-inline-start: clamp(0px, 1cqw, 14px);
    border-color: #5c76a7;
    background: #253453;
    color: #e4ecff;
    font-weight: 650;
  }
  .show-return:hover { background: #344b73; }
  :host([data-presenter]) {
    display: grid;
    grid-template-rows: auto minmax(0, 1fr) auto;
    gap: clamp(8px, 1.5cqh, 20px);
    padding: clamp(8px, 1.7cqw, 28px);
    background: #111318;
  }
  :host([data-presenter]) .show-workspace {
    position: static;
    display: grid;
    grid-template-columns: minmax(0, 1.85fr) minmax(0, 1fr);
    gap: clamp(8px, 1.5cqw, 20px);
  }
  :host([data-presenter]) .show-current, .show-next, .show-notes {
    position: static;
    display: grid;
    grid-template-rows: auto minmax(0, 1fr);
    min-height: 0;
    min-width: 0;
    border: 1px solid var(--show-border);
    border-radius: 11px;
    overflow: hidden;
    background: var(--show-surface);
  }
  .show-slide-caption, :host([data-presenter]) .show-current .show-slide-caption {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    border-block-end: 1px solid var(--show-border);
  }
  .show-slide-caption { padding: clamp(8px, 1.05cqw, 15px); }
  .show-slide-caption h2 { font-size: clamp(13px, 1.4cqw, 17px); }
  .show-notes select { color-scheme: dark; font: inherit; max-width: 100%; }
  .show-presenter-count { color: var(--show-accent); font-weight: 650; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .show-sidebar {
    grid-template-rows: minmax(0, .8fr) minmax(0, 1.2fr);
    gap: clamp(8px, 1.5cqh, 20px);
    min-width: 0;
    min-height: 0;
  }
  :host([data-presenter]) .show-sidebar { display: grid; }
  :host([data-presenter]) .slide-fit { position: relative; }
  .show-next .slide-fit p { color: var(--show-muted); padding: 6px; text-align: center; }
  .show-notes pre {
    overflow: auto;
    overscroll-behavior: contain;
    overflow-wrap: anywhere;
    white-space: pre-wrap;
    font: inherit;
    font-size: clamp(16px, 1.8cqw, 24px);
    line-height: 1.55;
    padding: 2px clamp(8px, 1.25cqw, 18px) 16px;
    color: #e2e8f4;
  }
  :host([data-presenter]) .show-rail {
    position: relative;
    inset: auto;
    opacity: 1;
    pointer-events: auto;
  }
  :host([data-presenter]) .show-toolbar { box-shadow: none; }
  @container (max-width: 740px) {
    .show-more { inset-inline-end: auto; inset-inline-start: 50%; translate: -50%; }
    :host([data-presenter]) .show-workspace {
      grid-template: minmax(0, 1fr) minmax(0, 1fr) / minmax(0, 1fr);
    }
    .show-sidebar { grid-template: minmax(0, 1fr) / minmax(0, 2fr) minmax(0, 3fr); gap: 8px; }
  }
  @container (max-width: 470px) {
    .show-toolbar { padding: 3px; gap: 3px; }
    .show-control-group { gap: 0; }
    .show-control-group + .show-control-group { padding-inline-start: 3px; }
    .show-toolbar .show-end { margin-inline-start: 0; padding-inline: 6px; }
    .show-counter { padding-inline: 4px; }
    .show-toolbar .show-end span, .show-counter svg { display: none; }
    :host([data-presenter]) .show-header { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 6px; }
    .show-return { grid-column: 1 / -1; justify-self: start; min-height: 44px; }
    .show-presenter-hint { font-size: 12px; }
  }
  @container (max-width: 340px) {
    .show-toolbar { gap: 0; padding-inline: 1px; }
    .show-control-group + .show-control-group { padding-inline-start: 0; }
    .show-toolbar button { min-width: 40px; }
    .show-toolbar .show-counter { font-size: 12px; }
  }
  @container (max-height: 440px) {
    :host([data-presenter]) .show-workspace {
      overflow: auto;
      grid-auto-rows: auto;
      min-height: 0;
    }
    .show-current, .show-next, .show-notes { min-height: 126px; }
  }
  @media (prefers-reduced-motion: reduce) {
    .show-rail { transition: none; }
  }
`;
