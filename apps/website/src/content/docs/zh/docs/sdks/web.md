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

跨 Vanilla JS、Vue 3、Svelte 5 或 Solid 的无框架挂载可直接使用已发布的 `@wasmoffice/web-element` 包（提供 `<wasmoffice-editor>` 及 `./vue`、`./svelte`、`./solid` 子路径）；共享协作会话详见 [实时协作 SDK](/zh/docs/sdks/collaboration/)。
