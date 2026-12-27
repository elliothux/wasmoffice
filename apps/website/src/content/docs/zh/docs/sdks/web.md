---
title: Web 与 Headless Worker
description: 使用框架无关的 mountWebEditor 或无 UI 的 *WorkerSession 在浏览器中运行文档逻辑。
---

当你的应用不使用 React（例如 Vue、Svelte、Angular 或原生 JS），或只需要在后台 Worker 中无 UI 读写与转换文档时，直接使用各格式包的 `web`、`headless` 或 `core` 入口。

## 无 UI Worker 会话

四个格式包均导出 `*WorkerSession`：

```ts
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";
import { XlsxWorkerSession } from "@wasmoffice/xlsx/headless";

const assets = await loadDocumentAssets(
  "xlsx",
  new URL("/wasmoffice/", location.href),
);
const session = await XlsxWorkerSession.open(assets.engine, assets.workerUrl);

try {
  await session.execute({ operation: "createXlsx" });
  const result = await session.execute({ operation: "exportXlsxPdf" });
  console.log(result);
} finally {
  await session.dispose();
}
```

## 优先级队列与取消

- 默认 `interactive`（P0）按接收顺序严格执行。
- `viewport`（P1）按 `coalesce` 键保留最新请求，避免拖动/缩放堆积。
- `background`（P2）支持取消，缩略图任务会在交互间隙让出执行机会。
- 所有异步入口均支持传入 `AbortSignal`；使用完毕必须显式调用 `dispose()` 释放 Worker。

## 同步核心入口

`@wasmoffice/<format>/core` 导出类型、生成协议（`protocol.generated.ts`）与同步工厂（`openDocx`、`openXlsx`、`openPptx`、`openPdf`），适合已有独立 Worker 或测试环境调用。使用完毕调用 `close()`。

## `<wasmoffice-editor>` 自定义元素（`@wasmoffice/web-element`）

`@wasmoffice/web-element` 通过单个 open ShadowRoot 封装四类编辑器，并将 React 19 作为直接依赖内置；Vue 3、Svelte 5、Solid、Angular 与纯 HTML 应用无需手动安装 React。

```sh
# npm
npm install --save-exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5

# pnpm
pnpm add --save-exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5

# bun
bun add --exact @wasmoffice/web-element@0.0.5 @wasmoffice/wasm@0.0.5
```

使用 `npx wasmoffice-assets copy --out public/wasmoffice` 复制静态资产，详见 [静态资产与 wasmoffice-assets](/zh/docs/assets/)。

### 原生 JS / HTML

```ts
import { registerWasmOfficeEditor } from "@wasmoffice/web-element";

registerWasmOfficeEditor();
```

```html
<wasmoffice-editor
  format="docx"
  theme="light"
  locale="zh-CN"
  style="display: block; height: 680px"
></wasmoffice-editor>
```

### Vue 3（`@wasmoffice/web-element/vue`）

```vue
<script setup lang="ts">
import { registerWasmOfficeEditor } from "@wasmoffice/web-element/vue";

registerWasmOfficeEditor();
</script>

<template>
  <wasmoffice-editor
    format="docx"
    theme="dark"
    locale="zh-CN"
    style="display: block; height: 680px"
  />
</template>
```

### Svelte 5（`@wasmoffice/web-element/svelte`）

```svelte
<script lang="ts">
  import { registerWasmOfficeEditor } from "@wasmoffice/web-element/svelte";

  registerWasmOfficeEditor();
</script>

<wasmoffice-editor
  format="docx"
  theme="dark"
  locale="zh-CN"
  style="display: block; height: 680px"
></wasmoffice-editor>
```

### Solid（`@wasmoffice/web-element/solid`）

```tsx
import { registerWasmOfficeEditor } from "@wasmoffice/web-element/solid";

registerWasmOfficeEditor();

export function App() {
  return (
    <wasmoffice-editor
      format="docx"
      theme="dark"
      locale="zh-CN"
      style={{ display: "block", height: "680px" }}
    />
  );
}
```

### 属性、事件与插槽

- **监听属性**：`format`（`docx` \| `xlsx` \| `pptx` \| `pdf`）、`theme`（`light` \| `dark` \| `system`）、`locale`（`en` \| `en-US` \| `zh-CN`）、`mode`、`engine-mode`（`react` \| `headless-canvas`）、`style-nonce`、`style`。
- **自定义事件**：`wasmoffice-ready`、`wasmoffice-change`、`wasmoffice-command`、`wasmoffice-error`、`wasmoffice-before-leave`。
- **插槽**：`toolbar`、`navigation`、`properties`、`status`、`actions`。

共享协作会话详见 [实时协作 SDK](/zh/docs/sdks/collaboration/)。
