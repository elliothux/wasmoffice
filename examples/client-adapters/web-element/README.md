# P45.1 / P45.2 `<wasmoffice-editor>` Custom Element & Consumer Harnesses

Status: **research prototype** (isolated outside the default `@wasmoffice/*` SDK dependency tree; no edits to root `package.json` or `packages/*/package.json`).

## Scope

1. **P45.1 Custom Element (`<wasmoffice-editor>`)**:
   - Files: `src/types.ts`, `src/format-loader.ts`, `src/wasmoffice-editor.ts`, `src/index.ts`.
   - Registration guarded via `customElements.get("wasmoffice-editor")`.
   - Scalar HTML attributes only: `format` (`docx` | `xlsx` | `pptx` | `pdf`), `theme` (`light` | `dark` | `system`), `locale` (`en` | `en-US` | `zh-CN`), `mode` (`edit` | `view`), `engine-mode` (`react` | `headless-canvas`), `style-nonce`.
   - Complex JS properties: `document`, `resources`, `plugins`, `recovery`, and callbacks `onSave`, `onError`, `onReady`, `onChange`.
   - Public methods & getters: `commands`, `getSnapshot()`, `subscribe()`, `open()`, `save()`, `close()`, `confirmLeave()`, `dispose()`, and `activeSubscriptionCount` (exact counter for leak checks).
   - Reuses one open `ShadowRoot` across connects, reparenting moves (`disconnectedCallback` waits a microtask before teardown), and reconnects.
   - Maps `toolbar`, `navigation`, `properties`, `status`, and `actions` to native `<slot name="...">` elements. Unassigned slots fall back to the default editor UI; slots assigned at mount suppress the duplicate built-in React slot region while projecting light-DOM controls into the slot area. Dynamic `slotchange` toggles slot visibility without remounting or discarding unsaved edits.
   - Changes to `theme`, `locale`, or `mode` call `setTheme`, `setLocale`, or `setMode` in-place (never reopening or discarding unsaved edits). `theme="system"` tracks `prefers-color-scheme` and removes the media query listener on theme switch or teardown.
   - `engine-mode="headless-canvas"` dynamically imports `@wasmoffice/<format>/web` (`mountWebEditor`) without React or `@wasmoffice/ui`.
   - Dispatches non-bubbling, non-composed `CustomEvent`s (`wasmoffice-ready`, `wasmoffice-change`, `wasmoffice-error`, `wasmoffice-command`, plus cancelable `wasmoffice-before-leave` for headless dirty close protection) with `bubbles: false, composed: false`.
   - Forwards inline `--wasmoffice-editor-*` CSS custom properties onto the mounted root inside `ShadowRoot` while allowing stylesheet-scoped custom properties to inherit naturally across Shadow DOM boundaries.
   - Format-scoped dynamic `import()` branches ensure bundlers emit isolated chunks per format and engine mode so initial load fetches only the requested format.

2. **P45.2 Consumer Harnesses** (100% offline, zero external CDN fetches):
   - **Vanilla JS** (`vanilla.html`, `src/vanilla-demo.ts`): slotted toolbar Save/Undo buttons projected via `slot="toolbar"`, `getSnapshot`/`subscribe` + `commands.subscribeCommand`, `confirmLeave` / cancel-leave flow, container reparenting without remount, and `dispose()` leak readout.
   - **Vue-compatible reactive harness** (`vue.html`, `src/vue-adapter.ts`, `src/vue-demo.ts`): offline Vue 3 Composition API-compatible `ref`/`computed`/`watch`/`onMounted`/`onBeforeUnmount` shim verifying `theme`/`locale`/`mode` attribute updates keep `openCount === 1` and preserve `documentId`/unsaved state. In a production Vue 3 app, swap imports to `"vue"` and configure `compilerOptions.isCustomElement = (tag) => tag === "wasmoffice-editor"`.
   - **Svelte-compatible store harness** (`svelte.html`, `src/svelte-adapter.ts`, `src/svelte-demo.ts`): offline Svelte Store-compatible `writable`/`readable` binding driving two side-by-side `<wasmoffice-editor>` instances with independent `--wasmoffice-editor-*` themes (teal light vs amber dark), isolated event logs, independent focus readouts, and independent shortcut roots.

## Reusable Components vs Host Responsibilities

| Layer                                 | Reused directly from SDK                                                                             | Owned by host / custom element adapter                                                                                     |
| ------------------------------------- | ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Document state, editing, layout, save | WasmGC engines (`@wasmoffice/<format>`)                                                              | None                                                                                                                       |
| Commands, shortcuts, plugin lifecycle | `EditorCommandRegistry`, `PluginHost`, `mountWebHost` (`@wasmoffice/web-core`)                       | Subscribing light-DOM buttons and forwarding custom element `wasmoffice-command` events                                    |
| Built-in UI & Shadow DOM styling      | `ProductEditor`, `mountProduct`, `EditorController` (`@wasmoffice/ui`, `@wasmoffice/react/<format>`) | Outer `<wasmoffice-editor>` single open `ShadowRoot`, `<slot>` fallback suppression, `theme="system"` media query listener |
| Leave confirmation & persistence      | React `confirmLeave`/`close` dialog & `onSave` callback                                              | Headless `wasmoffice-before-leave` prompt/confirmation handler, host file storage & CSP nonce policy                       |
| Multi-instance isolation              | Per-instance `ShadowRoot` shortcut listeners & CSS tokens                                            | `bubbles: false, composed: false` CustomEvents and per-instance container sizing                                           |

## Framework Adaptation Cost Findings

- **Vanilla JS**: Low cost. Direct custom element properties, events, and `commands.subscribeCommand` require ~30 lines of glue for slotted controls.
- **Vue 3**: Very low cost. Only `isCustomElement` compiler configuration plus thin `watch` bindings for scalar attributes and `onBeforeUnmount` cleanup are required; no framework-specific editor fork is needed.
- **Svelte**: Very low cost. Svelte's store contract (`subscribe`) maps directly onto `element.subscribe` and `commands.subscribeCommand`; two side-by-side instances stay isolated via non-composed events and per-instance Shadow DOM roots.
- **Shared wrapper verdict**: **Keep thin adapter; do not fork UI per framework.** The single `<wasmoffice-editor>` custom element covers Vanilla, Vue, and Svelte with minimal framework-specific glue.

## Build & Typecheck

```bash
# Typecheck against workspace source / built types
bun x tsc --project examples/client-adapters/web-element/tsconfig.json --noEmit

# Build ESM bundles with format-scoped lazy chunks into dist/
bun run examples/client-adapters/web-element/build.ts
```

Note: Building runtime bundles (`dist/`) and resolving `@wasmoffice/wasm/engine-source`, `@wasmoffice/wasm/assets.manifest`, and `packages/ui/dist/styles.js` requires built workspace artifacts from `moon run tools/build-packages.mbtx` (run after WasmGC engines are built in Wave 3.5).
