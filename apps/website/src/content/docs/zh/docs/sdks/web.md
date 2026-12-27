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

## 框架薄封装包（`@wasmoffice/vue`、`@wasmoffice/svelte`、`@wasmoffice/solid`）

三个框架包提供与 `@wasmoffice/react` 一致的 6 个子路径（`.`、`./docx`、`./xlsx`、`./pptx`、`./pdf`、`./collaboration`），直接内置 React 19 依赖，宿主无需手动安装 React。按单格式子路径导入时，打包产物和运行时请求仅包含当前格式。

### Vue 3（`@wasmoffice/vue`）

```vue
<script setup lang="ts">
import { PptxEditor } from "@wasmoffice/vue/pptx";

const doc = { name: "deck.pptx", blank: true as const };
</script>

<template>
  <div style="height: 680px">
    <PptxEditor :document="doc" theme="dark" locale="zh-CN" />
  </div>
</template>
```

支持具名插槽（`#toolbar`、`#navigation`、`#properties`、`#status`、`#actions`）、`@ready`/`@change`/`@error`/`@save` 事件、`useCollaboration`，以及 `./xlsx` 下的 `XlsxUdfStatus` / `useUdfRuntimeSnapshot`。

### Svelte 5（`@wasmoffice/svelte`）

```svelte
<script lang="ts">
  import { PptxEditor } from "@wasmoffice/svelte/pptx";

  const doc = { name: "deck.pptx", blank: true as const };
  let editor = $state(null);
</script>

<div style="height: 680px">
  <PptxEditor document={doc} theme="dark" locale="zh-CN" bind:editor />
</div>
```

支持 Svelte 5 snippet 插槽、`bind:editor`、`useCollaboration` 可读 store（`$snapshot`），以及 `./xlsx` 下的 `XlsxUdfStatus` / `useUdfRuntimeSnapshot`。

### Solid（`@wasmoffice/solid`）

```tsx
import { PptxEditor } from "@wasmoffice/solid/pptx";

export function App() {
  return (
    <div style={{ height: "680px" }}>
      <PptxEditor
        document={{ name: "deck.pptx", blank: true }}
        theme="dark"
        locale="zh-CN"
      />
    </div>
  );
}
```

支持 `ref` 回调、响应式 `slots` JSX 渲染、`useCollaboration` accessor，以及 `./xlsx` 下的 `XlsxUdfStatus` / `useUdfRuntimeSnapshot`。

## 自定义元素（`@wasmoffice/web-element`）

`@wasmoffice/web-element` 通过 open ShadowRoot 封装编辑器，并将 React 19 作为直接依赖内置，适合原生 JS、HTML、Angular 等宿主。

单格式场景请使用格式隔离子路径，确保不打包、不加载其他格式资源：

```ts
import { registerPptxEditor } from "@wasmoffice/web-element/pptx";

registerPptxEditor();
```

```html
<wasmoffice-pptx-editor
  theme="light"
  locale="zh-CN"
  style="display: block; height: 680px"
></wasmoffice-pptx-editor>
```

可用隔离子路径：`./docx`（`<wasmoffice-docx-editor>`）、`./xlsx`（`<wasmoffice-xlsx-editor>`）、`./pptx`（`<wasmoffice-pptx-editor>`）、`./pdf`（`<wasmoffice-pdf-editor>`）。

如需在同一标签内动态切换格式，从根入口导入：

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

使用 `npx wasmoffice-assets copy --out public/wasmoffice --formats pptx` 仅复制指定格式静态资产（省略 `--formats` 则复制全部四格式），详见 [静态资产与 wasmoffice-assets](/zh/docs/assets/)。

### 属性、事件与插槽

- **监听属性**：`format`（`docx` \| `xlsx` \| `pptx` \| `pdf`）、`theme`（`light` \| `dark` \| `system`）、`locale`（`en` \| `en-US` \| `zh-CN`）、`mode`、`engine-mode`（`react` \| `headless-canvas`）、`style-nonce`、`style`。
- **自定义事件**：`wasmoffice-ready`、`wasmoffice-change`、`wasmoffice-command`、`wasmoffice-error`、`wasmoffice-before-leave`。
- **插槽**：`toolbar`、`navigation`、`properties`、`status`、`actions`。

共享协作会话详见 [实时协作 SDK](/zh/docs/sdks/collaboration/)。
